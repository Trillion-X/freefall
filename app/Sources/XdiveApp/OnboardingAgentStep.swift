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

    /// Kept for regression tests (`OnboardingModelChangeTests`).
    static let demoLine = "Demo runs on this Mac and never acts. It shows a plan and where it would act. Pick a real model to get work done."

    @ViewBuilder var agentStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            signedInSection
            manualSection
        }
        // Ask each agent CLI whether it is signed in, once, when this page shows.
        .onAppear { if state.agentAccounts.isEmpty && !isStatic { state.checkAgentAccounts() } }
    }

    // MARK: Agents on this Mac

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
        VStack(alignment: .leading, spacing: 12) {
            if checkingAccounts {
                HStack(spacing: 8) {
                    if isStatic { Image(systemName: "hourglass").foregroundStyle(OB.ink2) } else { ProgressView().controlSize(.small) }
                    Text("Looking for agents on this Mac").font(.callout).foregroundStyle(OB.ink2)
                }
                .obLabel("Looking for agents on this Mac")
            } else if signedInCLIs.isEmpty {
                if !additionalInstalledHarnesses.isEmpty {
                    installedHarnessesGrid
                        .padding(8)
                        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
                } else {
                    Text("No signed-in agent found on this Mac. Set one up below.")
                        .font(.callout).foregroundStyle(OB.ink2)
                        .obLabel("No signed-in agent found on this Mac. Set one up below.")
                }
            } else {
                // Zero headings, zero subtitles, zero badges, zero dividers — pure quiet selection inside Liquid Glass.
                VStack(spacing: 4) {
                    ForEach(signedInCLIs, id: \.self) { cli in
                        accountRow(cli)
                    }
                    if !additionalInstalledHarnesses.isEmpty {
                        installedHarnessesGrid
                            .padding(.top, 8)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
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

    /// Minimal display strings for a signed-in agent CLI (name + crisp quiet button, zero subtitle).
    private func accountDisplay(_ cli: AgentCLI) -> (name: String, button: String, controlLabel: String, hint: String) {
        switch cli {
        case .codex:
            return ("ChatGPT", "Use", "Use ChatGPT", "Use your ChatGPT account")
        case .claude:
            return ("Claude", "Add key", "Add Anthropic key", "Connect Claude with an Anthropic API key")
        case .antigravity:
            return ("Antigravity", "Add key", "Add Gemini key", "Connect Antigravity with a Gemini API key")
        }
    }

    func accountRow(_ cli: AgentCLI) -> some View {
        let info = accountDisplay(cli)
        let rowID = "cli:\(cli.rawValue)"
        let hovered = hoveredAgentRow == rowID
        let selected: Bool = {
            if selectedHarnessID != nil { return false }
            switch cli.route {
            case .provider(let name): return state.provider == name
            case .manual: return false
            }
        }()
        return HStack(spacing: 12) {
            ProviderLogoView(
                provider: accountProviderKey(cli),
                size: 19,
                foreground: selected ? OB.actionText : nil
            )
            .frame(width: 36, height: 36)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(selected ? P.canopy : P.glassElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(selected ? Color.clear : P.glassBorder, lineWidth: 0.5)
            )
            Text(info.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(P.ink)
            Spacer(minLength: 10)
            if selected {
                Label("Selected", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.accentText).labelStyle(.titleAndIcon)
                    .obLabel("\(info.name): selected")
            } else {
                Button { use(cli) } label: {
                    Text(info.button)
                        .frame(minWidth: 56)
                }
                .buttonStyle(OBSecondaryButton())
                .obControl(info.controlLabel, hint: info.hint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(hovered ? P.glassHover : Color.clear)
        )
        .onHover { isOver in
            hoveredAgentRow = isOver ? rowID : (hoveredAgentRow == rowID ? nil : hoveredAgentRow)
        }
    }

    /// Clean, zero-subtitle, zero-badge adaptive grid of installed local harnesses & runtimes
    /// (T3 Code, OpenCode, Hermes, Cursor, Ollama, MLX, etc.).
    private var installedHarnessesGrid: some View {
        let items = additionalInstalledHarnesses
        let colCount = items.count >= 5 ? 3 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: colCount)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(items) { harness in
                installedHarnessRow(harness)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }

    private func installedHarnessRow(_ item: HarnessStatus) -> some View {
        let rowID = "harness:\(item.id)"
        let hovered = hoveredAgentRow == rowID
        let isLocalRuntime = item.id == "ollama" || item.id == "mlx"
        let selected = selectedHarnessID == item.id || (selectedHarnessID == nil && isLocalRuntime && state.provider == "Local")

        return Button {
            selectedHarnessID = item.id
            if isLocalRuntime {
                pick("Local")
                withAnimation(pageAnimation) { manualOpen = true }
            }
        } label: {
            HStack(spacing: 10) {
                ProviderLogoView(
                    provider: item.id,
                    size: 16,
                    foreground: selected ? OB.actionText : nil
                )
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? P.canopy : P.glassElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? Color.clear : P.glassBorder, lineWidth: 0.5)
                )

                Text(item.definition.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OB.accentText)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(selected ? OB.cardOn : (hovered ? P.glassHover : P.glassWell.opacity(0.45)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(selected ? P.canopy.opacity(0.60) : P.glassBorder.opacity(0.6), lineWidth: selected ? 1 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveredAgentRow = isOver ? rowID : (hoveredAgentRow == rowID ? nil : hoveredAgentRow)
        }
        .obControl(item.definition.name, hint: "Use \(item.definition.name)", value: selected ? "Selected" : "Not selected")
    }

    func use(_ cli: AgentCLI) {
        selectedHarnessID = nil
        switch cli.route {
        case .provider(let name):
            pick(name)
            withAnimation(pageAnimation) { manualOpen = false }
        case .manual(let name):
            pick(name)
            withAnimation(pageAnimation) { manualOpen = true }
        }
    }

    // MARK: Inline key setup (shown only when a key provider is chosen or no signed-in account exists)

    @ViewBuilder var manualSection: some View {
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
