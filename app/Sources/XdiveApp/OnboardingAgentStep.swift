import AppKit
import XdiveClient
import XdiveCore
import SwiftUI

/// Where a pasted key is: not checked yet, being checked, or the answer.
enum KeyCheckPhase: Equatable {
    case idle, checking
    case done(KeyCheck.Verdict)
}

private enum OnboardingAgentHelp {
    static let connectAnyAI = SettingHelpContent(
        id: "onboarding.connect-any-ai",
        title: "Connect any AI",
        summary: "Paste this setup prompt into any chat you already use — Claude, ChatGPT, Cursor, T3 Code, Antigravity, phone, or teammates. Connect as many at once as you want, with zero API keys."
    )
}

/// Step 2, Connect any AI:
/// 1. Primary zero-key path: copy a 1-line setup prompt and paste it into any AI chat anywhere.
/// 2. Multi-connect any detected apps/harnesses on this Mac (vibrant green Connected, never single-select).
/// 3. Optional collapsed disclosure for standalone API keys (never shown by default).
extension OnboardingView {
    static let manualProviders: [(value: String, title: String)] = [
        ("OpenAI", "OpenAI"), ("Anthropic", "Anthropic"), ("Gemini", "Gemini"),
        ("OpenRouter", "OpenRouter"), ("DeepSeek", "DeepSeek"), ("Local", "Ollama"),
    ]

    static let universalConnectPrompt =
        "Connect to my xdive session on this Mac using the xdive MCP server (setup docs: https://goxdive.com/setup) so you can see my screen, draw on your own layer, and talk with me live."

    var chosen: BrainLaunch.Provider { BrainLaunch.provider(named: state.provider) }
    var hasKey: Bool { chosen.keyAccount.map { state.keyIsSaved($0) } ?? true }

    var checkingAccounts: Bool { state.agentAccounts.isEmpty || state.agentAccounts.values.contains(.checking) }
    var signedInCLIs: [AgentCLI] { AgentAccounts.signedIn(state.agentAccounts) }

    /// Collapsed by default in the Connect-any-AI flow; opens only when explicitly toggled
    /// (or when a static test requests `manualOpen == true`).
    var showManual: Bool {
        manualOpen ?? false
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
        state.chooseModel(name)
        if state.provider != before {
            keyDraft = KeychainDraft()
            keyCheck = .idle
        }
    }

    /// Kept for regression tests (`OnboardingModelChangeTests`).
    static let demoLine = "Demo runs on this Mac and never acts. It shows a plan and where it would act. Pick a real model to get work done."

    @ViewBuilder var agentStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            universalConnectCard
            detectedAppsSection
            optionalManualDisclosure
        }
        .onAppear { if state.agentAccounts.isEmpty && !isStatic { state.checkAgentAccounts() } }
    }

    // MARK: - 1. Primary Hero: Connect any AI chat (Zero API keys, infinite simultaneous AIs)

    private var universalConnectCard: some View {
        let isDark = scheme == .dark
        let tileSize: CGFloat = 34
        let tileShape = RoundedRectangle(cornerRadius: round(tileSize * 0.27), style: .continuous)

        return UnifiedActionCard(spacing: 0, showBorder: true) {
            HStack(spacing: Theme.Space.s12) {
                Image(systemName: copiedConnectPrompt ? "checkmark" : "link")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(copiedConnectPrompt ? OB.ok : P.ink)
                    .frame(width: tileSize, height: tileSize)
                    .background(
                        tileShape
                            .fill(isDark ? Color.white.opacity(0.09) : Color.white)
                            .shadow(
                                color: Color.black.opacity(isDark ? 0.14 : 0.045),
                                radius: 1.5,
                                y: 0.75
                            )
                    )
                    .overlay(
                        tileShape
                            .strokeBorder(
                                copiedConnectPrompt
                                    ? OB.ok.opacity(0.65)
                                    : (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)),
                                lineWidth: copiedConnectPrompt ? 1.0 : 0.5
                            )
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("Paste into any AI chat")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        if isStatic {
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(P.ink3)
                                .accessibilityHidden(true)
                        } else {
                            SettingHelpButton(OnboardingAgentHelp.connectAnyAI)
                        }
                    }
                    Text(copiedConnectPrompt
                        ? "Copied. Paste into Claude, ChatGPT, Cursor, or any chat."
                        : "Works with every AI you already pay for")
                        .font(T.callout)
                        .foregroundStyle(copiedConnectPrompt ? OB.ok : P.ink2)
                        .lineLimit(1)
                }

                Spacer(minLength: Theme.Space.s8)

                Button {
                    copyUniversalConnectPrompt()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedConnectPrompt ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(copiedConnectPrompt ? OB.ok : P.ink)
                        Text(copiedConnectPrompt ? "Copied" : "Copy setup prompt")
                            .foregroundStyle(copiedConnectPrompt ? OB.ok : P.ink)
                    }
                }
                .buttonStyle(OBSecondaryButton())
                .fixedSize()
                .obControl(
                    "Copy setup prompt",
                    hint: "Copies a one-line setup prompt to paste into any AI chat so it joins your screen with zero API keys."
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private func copyUniversalConnectPrompt() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(Self.universalConnectPrompt, forType: .string)
        withAnimation(.easeOut(duration: 0.18)) {
            copiedConnectPrompt = true
        }
    }

    // MARK: - 2. Detected apps on this Mac (Multi-connect — never mutually exclusive single-pick)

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

    @ViewBuilder var detectedAppsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if checkingAccounts {
                HStack(spacing: 8) {
                    if isStatic { Image(systemName: "hourglass").foregroundStyle(OB.ink2) } else { ProgressView().controlSize(.small) }
                    Text("Looking for AI apps on this Mac").font(.callout).foregroundStyle(OB.ink2)
                }
                .obLabel("Looking for AI apps on this Mac")
            } else if !signedInCLIs.isEmpty || !additionalInstalledHarnesses.isEmpty {
                UnifiedActionCard(spacing: 4, showBorder: true) {
                    ForEach(signedInCLIs, id: \.self) { cli in
                        accountRow(cli)
                    }
                    ForEach(additionalInstalledHarnesses) { harness in
                        installedHarnessRow(harness)
                    }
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

    private func accountDisplayName(_ cli: AgentCLI) -> String {
        switch cli {
        case .codex: return "ChatGPT"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    private func accountID(_ cli: AgentCLI) -> String {
        switch cli {
        case .codex: return "cli:codex"
        case .claude: return "cli:claude"
        case .antigravity: return "cli:antigravity"
        }
    }

    private func isAccountConnected(_ cli: AgentCLI) -> Bool {
        if connectedAgentIDs.contains(accountID(cli)) { return true }
        if case .provider(let name) = cli.route, state.provider == name { return true }
        return false
    }

    private func uniformAgentRow(
        logoKey: String,
        name: String,
        connected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        UnifiedActionRow(
            title: name,
            selected: connected,
            verticalPadding: 5
        ) {
            ProviderLogoView(
                provider: logoKey,
                size: 18,
                foreground: nil
            )
        } trailing: {
            if connected {
                Button(action: action) {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(OB.ok)
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain)
                .obControl("\(name): connected", hint: "Disconnect \(name) from onboarding selection")
            } else {
                Button(action: action) {
                    Text("Connect")
                        .frame(minWidth: 64)
                }
                .buttonStyle(OBSecondaryButton())
                .obControl("Connect \(name)", hint: "Connect \(name) alongside your other AIs")
            }
        }
    }

    func accountRow(_ cli: AgentCLI) -> some View {
        let name = accountDisplayName(cli)
        let id = accountID(cli)
        let connected = isAccountConnected(cli)
        return uniformAgentRow(
            logoKey: accountProviderKey(cli),
            name: name,
            connected: connected,
            action: { toggleAccount(cli, id: id) }
        )
    }

    private func installedHarnessRow(_ item: HarnessStatus) -> some View {
        let isLocalRuntime = item.id == "ollama" || item.id == "mlx"
        let connected = connectedAgentIDs.contains(item.id)
            || (isLocalRuntime && state.provider == "Local")
        return uniformAgentRow(
            logoKey: item.id,
            name: item.definition.name,
            connected: connected,
            action: {
                if connectedAgentIDs.contains(item.id) {
                    connectedAgentIDs.remove(item.id)
                } else {
                    connectedAgentIDs.insert(item.id)
                    if isLocalRuntime {
                        pick("Local")
                    }
                }
            }
        )
    }

    private func toggleAccount(_ cli: AgentCLI, id: String) {
        if connectedAgentIDs.contains(id) {
            connectedAgentIDs.remove(id)
        } else {
            connectedAgentIDs.insert(id)
            if case .provider(let name) = cli.route {
                pick(name)
            }
        }
    }

    // MARK: - 3. Optional standalone API key setup (Collapsed by default, custom styling, zero blue system borders)

    @ViewBuilder var optionalManualDisclosure: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(pageAnimation) {
                    manualOpen = !showManual
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showManual ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(OB.ink2)
                    Text("Use your own API key instead (optional)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(OB.ink2)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .obControl(
                "Use your own API key instead",
                hint: "Optional: expand to paste an API key for a standalone built-in voice brain"
            )

            if showManual {
                manualSection
            }
        }
    }

    @ViewBuilder var manualSection: some View {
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
                Text(dataLine(state.provider)).font(.system(.callout, weight: .semibold)).foregroundStyle(OB.ink)
            }
        }
        .padding(16)
        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
    }

    private func obInputBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let isDark = scheme == .dark
        return content()
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(P.glassBorder, lineWidth: 0.75)
            )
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
                            obInputBox {
                                SecureField("Paste your \(chosen.name) key", text: $keyDraft.value)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13))
                                    .foregroundStyle(OB.ink)
                                    .onSubmit(checkAndSaveKey)
                            }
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
                    obInputBox {
                        TextField("Model", text: $state.model)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(OB.ink)
                            .onSubmit { state.applyBrainSettings() }
                    }
                    .frame(width: 220)
                }
            }
            .obControl("Model name", hint: "The model id for \(chosen.name). The default is fine.")
        }
    }

    func checkAndSaveKey() {
        guard chosen.keyAccount != nil, keyDraft.canSave, keyCheck != .checking else { return }
        let provider = chosen.name, key = keyDraft.value
        keyCheck = .checking
        Task { @MainActor in
            let base = KeyCheck.vendor(provider: provider).flatMap { state.brainBaseURL(vendor: $0) }
            let env = ProcessInfo.processInfo.environment
            let cleartext = (env["XDIVE_ALLOW_CLEARTEXT_BASE_URL"] ?? XdiveDataMove.legacyEnv("ALLOW_CLEARTEXT_BASE_URL", in: env)) == "1"
            let verdict = await KeyCheck.check(provider: provider, key: key, baseURL: base, allowCleartext: cleartext,
                                               send: Self.send)
            guard state.provider == provider, keyDraft.value == key else { return }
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

    static func send(_ request: URLRequest) async -> Int? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
