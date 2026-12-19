import XdiveClient
import XdiveCore
import SwiftUI

/// Where a pasted key is: not checked yet, being checked, or the answer.
enum KeyCheckPhase: Equatable {
    case idle, checking
    case done(KeyCheck.Verdict)
}

/// Step 1, Agent: accounts already signed in on this Mac first ("Use
/// ChatGPT"), then Configure manually (a key into the login Keychain,
/// checked before it is saved, or Ollama on this Mac), then the Demo model.
extension OnboardingView {
    static let manualProviders: [(value: String, title: String)] = [
        ("OpenAI", "OpenAI"), ("Anthropic", "Anthropic"), ("Gemini", "Gemini"),
        ("OpenRouter", "OpenRouter"), ("DeepSeek", "DeepSeek"), ("Local", "Ollama"),
    ]

    var chosen: BrainLaunch.Provider { BrainLaunch.provider(named: state.provider) }
    var hasKey: Bool { chosen.keyAccount.map { state.keyIsSaved($0) } ?? true }

    var checkingAccounts: Bool { state.agentAccounts.isEmpty || state.agentAccounts.values.contains(.checking) }
    var signedInCLIs: [AgentCLI] { AgentAccounts.signedIn(state.agentAccounts) }

    /// Open when nothing is signed in, or when a manual provider is already
    /// set up (its key saved, or Ollama). A first run on the default provider
    /// with no key and a signed-in account keeps it folded: the account comes first.
    var showManual: Bool {
        let manual = Self.manualProviders.contains { $0.value == state.provider }
        return manualOpen ?? (signedInCLIs.isEmpty && !checkingAccounts || manual && hasKey)
    }

    /// Who receives data with this provider, from the same rule as the
    /// disclosure (Live off, as it is during setup).
    func dataLine(_ provider: String) -> String {
        let model = provider == state.provider ? state.model : ModelChoice.preselectedModel(provider: provider)
        let r = Disclosure.recipients(provider: provider, model: model, liveProvider: nil,
                                      openAIKey: state.keyIsSaved("OPENAI_API_KEY"),
                                      localBaseURL: state.localBaseURL, voiceLocal: state.voiceStaysLocal)
        return r.isEmpty ? "Data stays on this Mac" : "Data goes to \(Disclosure.list(r))"
    }

    func pick(_ name: String) {
        let before = state.provider
        state.chooseModel(name)  // restarts a running brain (Run onboarding again)
        if state.provider != before {
            keyDraft = KeychainDraft()
            keyCheck = .idle
        }
    }

    /// Under the Demo model. Not "nothing leaves this Mac": with a saved key,
    /// speech to text and the safety check still go to that company.
    static let demoLine = "Demo runs on this Mac and never acts. It shows a plan and where it would act. Pick a real model to get work done."

    static let firstLookHint = "A dry run with no model, no key and no permission: xdive turns the words into a "
        + "scroll and shows it. Nothing moves, nothing is captured and nothing leaves this Mac."

    /// What the first look did, in one line; nil before it ran.
    var firstLookLine: String? {
        switch state.firstLookState {
        case .idle: return nil
        case .running: return state.brainNote ?? "Starting xdive on this Mac"
        case .done:
            let time = state.firstLookMS.map { " in \($0) ms" } ?? ""
            return "Done\(time): \u{201C}\(AppState.instantDemoText)\u{201D} became a scroll, with no model. Dry run, nothing moved."
        case .failed(let why): return why
        }
    }

    /// "See it work first", before any choice: the instant dry run (OnboardingFlow.firstLookAllowed).
    @ViewBuilder var firstLookSection: some View {
        if state.firstLookAvailable || state.firstLookState != .idle {
            HStack(spacing: 10) {
                Button(state.firstLookState == .idle ? "See it work first: try \u{201C}\(AppState.instantDemoText)\u{201D}"
                                                     : "Try \u{201C}\(AppState.instantDemoText)\u{201D} again") {
                    state.runFirstLook()
                }
                .buttonStyle(OBTextButton(accent: true))
                .disabled(state.firstLook || !state.firstLookAvailable)
                .obControl("See it work first: try \(AppState.instantDemoText)", hint: Self.firstLookHint)
                if let line = firstLookLine {
                    Text(line).font(.callout).foregroundStyle(OB.ink2).lineLimit(2)
                        .obLabel(line)
                }
            }
        }
    }

    @ViewBuilder var agentStep: some View {
        VStack(alignment: .leading, spacing: 11) {
            LightspeedProofView()
            firstLookSection
            signedInSection
            manualSection
        }
        // Ask each agent CLI whether it is signed in, once, when this page shows.
        .onAppear { if state.agentAccounts.isEmpty && !isStatic { state.checkAgentAccounts() } }
    }

    // MARK: Signed in on this Mac

    /// Installed V80-7 local harnesses not already shown in `signedInCLIs` (no duplicate Codex / Claude / Antigravity rows).
    var additionalInstalledHarnesses: [HarnessStatus] {
        var covered = Set<String>()
        for cli in signedInCLIs {
            switch cli {
            case .codex: covered.insert("codex")
            case .claude: covered.insert("claude-code")
            case .antigravity: covered.insert("antigravity")
            }
        }
        return detectedHarnesses.filter { $0.installed && !covered.contains($0.id) }
    }

    @ViewBuilder var signedInSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Signed in on this Mac").font(.system(size: 14, weight: .semibold)).foregroundStyle(OB.ink)
                    .obLabel("Signed in on this Mac").accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Check again") {
                    state.checkAgentAccounts()
                    detectedHarnesses = previewHarnesses ?? HarnessCatalog.detectInstalled()
                }
                    .buttonStyle(OBTextButton(accent: true))
                    .disabled(checkingAccounts && !state.agentAccounts.isEmpty)
                    .obControl("Check again", hint: "Asks the Codex, Claude and Antigravity command line tools again whether they are signed in")
            }
            if checkingAccounts {
                HStack(spacing: 8) {
                    if isStatic { Image(systemName: "hourglass").foregroundStyle(OB.ink2) } else { ProgressView().controlSize(.small) }
                    Text("Looking for agents signed in on this Mac").font(.callout).foregroundStyle(OB.ink2)
                }
                .obLabel("Looking for agents signed in on this Mac")
            } else if signedInCLIs.isEmpty {
                Text("No signed-in agent found on this Mac. Set one up below.")
                    .font(.callout).foregroundStyle(OB.ink2)
                    .obLabel("No signed-in agent found on this Mac. Set one up below.")
            } else {
                // Zero horizontal dividers — clean generous spacing & subtle hover tint inside unified Liquid Glass.
                VStack(spacing: 3) {
                    ForEach(signedInCLIs, id: \.self) { cli in
                        accountRow(cli)
                    }
                    if !additionalInstalledHarnesses.isEmpty {
                        installedHarnessesGrid
                            .padding(.top, 4)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
            }
            if !checkingAccounts && signedInCLIs.isEmpty && !additionalInstalledHarnesses.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Also installed on this Mac")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(P.ink2)
                    installedHarnessesGrid
                        .padding(6)
                        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
                }
            }
            if !checkingAccounts, [.signedOut, .apiKeyOnly].contains(state.agentAccounts[.codex]) || state.chatgptSigningIn != .idle {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sign in with ChatGPT to use your plan without an API key.")
                        .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                    ChatGPTSignInControls(state: state)
                }
            }
        }
    }

    func accountProviderKey(_ cli: AgentCLI) -> String {
        switch cli {
        case .codex: return "openai"
        case .claude: return "claude"
        case .antigravity: return "antigravity"
        }
    }

    /// Crisp 1-line display strings for a signed-in agent CLI (zero wall of subtext).
    private func accountDisplay(_ cli: AgentCLI) -> (name: String, button: String, line: String) {
        let fallback: (String, String, String) = {
            switch cli {
            case .codex:
                return ("ChatGPT", "Use ChatGPT", "Your ChatGPT plan — no API key needed.")
            case .claude:
                return ("Claude", "Add Anthropic key", "Connect with an Anthropic API key.")
            case .antigravity:
                return ("Antigravity", "Add Gemini key", "Connect with a Gemini API key today.")
            }
        }()
        let rawName = cli.accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawButton = cli.buttonTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (rawName.isEmpty || rawName == cli.rawValue) ? fallback.0 : rawName
        let button = rawButton.isEmpty ? fallback.1 : rawButton
        return (name, button, fallback.2)
    }

    func accountRow(_ cli: AgentCLI) -> some View {
        let info = accountDisplay(cli)
        let rowID = "cli:\(cli.rawValue)"
        let hovered = hoveredAgentRow == rowID
        let selected: Bool = {
            switch cli.route {
            case .provider(let name): return state.provider == name
            case .manual: return false
            }
        }()
        let subtitle: String = {
            if case .provider(let name) = cli.route {
                return "\(info.line) \(dataLine(name))."
            }
            return info.line
        }()
        return HStack(spacing: 12) {
            ProviderLogoView(
                provider: accountProviderKey(cli),
                size: 19,
                foreground: selected ? OB.actionText : nil
            )
            .frame(width: 34, height: 34)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(selected ? P.canopy : P.glassElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(selected ? Color.clear : P.glassBorder, lineWidth: 0.5)
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink2)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 10)
            if selected {
                Label("Selected", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(OB.accentText).labelStyle(.titleAndIcon)
                    .obLabel("\(info.name): selected")
            } else {
                Button(info.button) { use(cli) }
                    .buttonStyle(OBSecondaryButton())
                    .obControl(info.button, hint: subtitle)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(hovered ? P.glassHover : Color.clear)
        )
        .onHover { isOver in
            hoveredAgentRow = isOver ? rowID : (hoveredAgentRow == rowID ? nil : hoveredAgentRow)
        }
    }

    /// Clean, zero-divider adaptive grid of all other V80-7 installed local harnesses & runtimes
    /// (T3 Code, OpenCode, Pi, Hermes, Cursor, Windsurf, Aider, Goose, Ollama, MLX, etc.).
    private var installedHarnessesGrid: some View {
        let items = additionalInstalledHarnesses
        let colCount = items.count >= 5 ? 3 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: colCount)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(items) { harness in
                installedHarnessRow(harness, compact: colCount == 3)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }

    private func harnessCalmSummary(_ item: HarnessStatus) -> String {
        switch item.id {
        case "ollama": return "Local models on this Mac."
        case "mlx": return "Apple Silicon local models."
        case "opencode": return "Ready via MCP or ACP."
        case "t3-code": return "Ready via ACP or MCP."
        case "hermes": return "Ready via MCP or socket."
        case "pi": return "Ready via MCP or ACP."
        case "cursor": return "Ready via Cursor MCP."
        case "windsurf": return "Ready via Cascade MCP."
        case "aider": return "Local OpenAI route."
        case "goose": return "Ready as Goose extension."
        case "zed-acp": return "Ready via Zed ACP."
        default:
            return "Ready via \(item.connectMode.uppercased())."
        }
    }

    private func installedHarnessRow(_ item: HarnessStatus, compact: Bool = false) -> some View {
        let rowID = "harness:\(item.id)"
        let hovered = hoveredAgentRow == rowID
        let isLocalRuntime = item.id == "ollama" || item.id == "mlx"
        let selected = isLocalRuntime && state.provider == "Local"
        let summary = harnessCalmSummary(item)

        return Button {
            if isLocalRuntime {
                pick("Local")
                withAnimation(pageAnimation) { manualOpen = true }
            }
        } label: {
            HStack(spacing: compact ? 8 : 10) {
                ProviderLogoView(
                    provider: item.id,
                    size: compact ? 15 : 16,
                    foreground: selected ? OB.actionText : nil
                )
                .frame(width: compact ? 26 : 28, height: compact ? 26 : 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? P.canopy : P.glassElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? Color.clear : P.glassBorder, lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 4) {
                        Text(item.definition.name)
                            .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(selected ? "Selected" : (isLocalRuntime ? "Local" : "Ready"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(selected ? OB.accentText : P.landed)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill(selected ? P.canopySoft : P.landedSoft)
                            )
                    }
                    Text(summary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(hovered ? P.glassHover : P.glassWell.opacity(0.45))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredAgentRow = isOver ? rowID : (hoveredAgentRow == rowID ? nil : hoveredAgentRow)
        }
        .obControl(item.definition.name, hint: summary)
    }

    func use(_ cli: AgentCLI) {
        switch cli.route {
        case .provider(let name): pick(name)
        case .manual(let name):
            pick(name)
            withAnimation(pageAnimation) { manualOpen = true }
        }
    }

    // MARK: Configure manually

    @ViewBuilder var manualSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { withAnimation(pageAnimation) { manualOpen = !showManual } } label: {
                    Label("Configure manually", systemImage: showManual ? "chevron.down" : "chevron.right")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(OBTextButton())
                .obControl("Configure manually", hint: "An API key, kept in the Keychain, or a model running on this Mac",
                           value: showManual ? "Open" : "Closed")
                Spacer(minLength: 8)
                if state.provider != "Demo" {
                    Button("Just looking? Use the Demo model") { pick("Demo") }
                        .buttonStyle(OBTextButton(accent: true))
                        .obControl("Just looking? Use the Demo model", hint: "A scripted model with no key and no network, for a first look")
                }
            }
            if state.provider == "Demo" {
                HStack(spacing: 10) {
                    OBStatusTag(on: true, onText: "Demo model")
                    Text(Self.demoLine).font(.system(size: 12.5)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if showManual {
                VStack(alignment: .leading, spacing: 14) {
                    OBSegments(label: "Provider", options: Self.manualProviders,
                               selection: Binding(get: { state.provider }, set: { pick($0) }))
                    if Self.manualProviders.contains(where: { $0.value == state.provider }) {
                        if state.provider == "Local" {
                            Text(BrainLaunch.localPullHint(model: state.model))
                                .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                        } else {
                            keyRow
                        }
                        modelRow
                        ModelPicksNote(provider: state.provider, model: state.model)
                        Text(dataLine(state.provider)).font(.system(.callout, weight: .semibold)).foregroundStyle(OB.ink)
                    }
                    if !state.chatgptSignIn.usable, state.chatgptSignIn != .unchecked, state.chatgptSignIn != .missing {
                        Label("ChatGPT plan: \(state.chatgptSignIn.summary)", systemImage: "info.circle")
                            .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
                .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
            }
        }
    }

    @ViewBuilder var keyRow: some View {
        if let account = chosen.keyAccount {
            HStack(spacing: 10) {
                if hasKey && !keyDraft.replacing {
                    OBStatusTag(on: true, onText: keyCheck == .done(.notVerified) ? "Key saved, not verified" : "Key saved in Keychain")
                    Button("Replace") { keyDraft.beginReplacement(); keyCheck = .idle }.buttonStyle(OBTextButton(accent: true))
                        .obControl("Replace key", hint: "Paste a new \(chosen.name) key")
                } else {
                    Group {
                        if isStatic {
                            OBFieldLook(text: "Paste your \(chosen.name) key", placeholder: true)
                        } else {
                            SecureField("Paste your \(chosen.name) key", text: $keyDraft.value)
                                .textFieldStyle(.roundedBorder).font(.body)
                                .onSubmit(checkAndSaveKey)
                        }
                    }
                    .obControl("\(chosen.name) API key", hint: "Checked with \(chosen.name), then saved to the login Keychain, never to a file. Return does this.")
                    Button(keyCheck == .checking ? "Checking" : "Check and save", action: checkAndSaveKey)
                        .buttonStyle(OBSecondaryButton())
                        .disabled(!keyDraft.canSave || keyCheck == .checking)
                        .obControl("Check and save key", hint: "Asks \(chosen.name) whether the key works (a free request, no screenshot), then saves it to the login Keychain")
                }
            }
            if case .done(let verdict) = keyCheck {
                HStack(spacing: 10) {
                    Label(verdict.message, systemImage: verdict.saves ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(verdict.saves ? OB.ok : OB.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .obLabel(verdict.message)
                    if (verdict == .unreachable || verdict == .refused) && keyDraft.canSave {
                        Button("Save without checking") {
                            saveKey()
                            if hasKey { keyCheck = .done(.notVerified) }
                        }
                        .buttonStyle(OBTextButton(accent: true))
                            .obControl("Save without checking", hint: "Saves the key to the login Keychain without asking \(chosen.name)")
                    }
                }
            }
            if keyDraft.saveFailed {
                Label("Could not save to Keychain. Try again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(OB.ink)
            }
            Text("Get one at \(chosen.keyHint). Kept as \(account) in your login Keychain.")
                .font(.callout).foregroundStyle(OB.ink2)
        }
    }

    var modelRow: some View {
        HStack(spacing: 10) {
            Text("Model").font(.system(.callout, weight: .semibold)).foregroundStyle(OB.ink2)
            Group {
                if isStatic {
                    OBFieldLook(text: state.model, mono: true).frame(width: 220)
                } else {
                    TextField("Model", text: $state.model).font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onSubmit { state.applyBrainSettings() }  // as in Settings: a running brain picks it up
                }
            }
            .obControl("Model name", hint: "The model id for \(chosen.name). The default is fine.")
        }
    }

    /// Asks the provider whether the key works (one free request, no
    /// screenshot), then saves it. A refused key is not saved; with no answer
    /// the user may save it anyway.
    func checkAndSaveKey() {
        guard chosen.keyAccount != nil, keyDraft.canSave, keyCheck != .checking else { return }
        let provider = chosen.name, key = keyDraft.value
        keyCheck = .checking
        Task { @MainActor in
            // Where the brain will send this key: a custom base URL (a gateway) when one is set.
            let base = KeyCheck.vendor(provider: provider).flatMap { state.brainBaseURL(vendor: $0) }
            let cleartext = ProcessInfo.processInfo.environment["FREEFALL_ALLOW_CLEARTEXT_BASE_URL"] == "1"
            let verdict = await KeyCheck.check(provider: provider, key: key, baseURL: base, allowCleartext: cleartext,
                                               send: Self.send)
            guard state.provider == provider, keyDraft.value == key else { return }  // changed meanwhile
            keyCheck = .done(verdict)
            if verdict.saves { saveKey() }
        }
    }

    func saveKey() {
        guard let account = chosen.keyAccount else { return }
        if keyDraft.save(using: { KeychainStore.save($0, account: account) }) {
            state.keySaved(account: account)
        }
    }

    /// The key check's network: an ephemeral session (no cookies, no cache).
    static func send(_ request: URLRequest) async -> Int? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
