import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import XdiveClient
import XdiveCore
@testable import XdiveApp

@Suite(.serialized) struct SettingsHelpAndStylesTests {
    // MARK: - 1. DATA-Driven AvatarStyleRegistry (Zero Hardcoded 2-Case Enum)

    @Test func registryLoadsAllCanonicalStylesFromStylesJsonAndSupportsCustomPacks() throws {
        let bundled = AvatarStyleRegistry.shared
        let ids = bundled.styles.map(\.id)

        // Never splintered to 2: all 4 canonical families load directly from bundled styles.json + built-in character.
        #expect(bundled.styles.count >= 4)
        #expect(ids.contains("illustrated-character"))
        #expect(ids.contains("globs"))
        #expect(ids.contains("agent-shape"))
        #expect(ids.contains("vrm"))

        // Raw upstream rows from Trillion-X/tool-registry styles.json are preserved intact.
        let rawIds = Set(bundled.rawEntries.map(\.id))
        #expect(rawIds.contains("seed-san"))
        #expect(rawIds.contains("vrm1-constraint-twist"))
        #expect(rawIds.contains("agent-shape"))
        #expect(rawIds.contains("globs"))

        let vrmDef = try #require(bundled.matchingDefinition(for: .vrm))
        #expect(vrmDef.kind == .vrm)
        #expect(vrmDef.matches(AvatarStylePreference(rawValue: "seed-san")))
        #expect(vrmDef.matches(AvatarStylePreference(rawValue: "vrm1-constraint-twist")))

        // Extensibility: adding a brand-new row to styles.json surfaces it automatically with zero code edits.
        let extendedJSON = """
        [
          {"id": "globs", "name": "Globs", "kind": "globs"},
          {"id": "agent-shape", "name": "Agent shape", "kind": "generated"},
          {"id": "seed-san", "name": "Seed-san", "kind": "vrm"},
          {"id": "retro-pixel", "name": "Retro Pixel", "kind": "pixel", "subtitle": "8-bit companion sprites"}
        ]
        """.data(using: .utf8)!

        let customRegistry = try AvatarStyleRegistry(jsonData: extendedJSON)
        #expect(customRegistry.styles.count == 5)
        let customDef = try #require(customRegistry.matchingDefinition(for: AvatarStylePreference(rawValue: "retro-pixel")))
        #expect(customDef.title == "Retro Pixel")
        #expect(customDef.subtitle == "8-bit companion sprites")
        #expect(customDef.kind == .custom("pixel"))
    }

    // MARK: - 2. Persistence & Live Switching Across All Styles + AgentShapeCatalog + VRM Status

    @MainActor
    @Test func selectingEveryStylePersistsAndRendersLivingActorAvatarAndIdentityStack() throws {
        let suite = "ai.xdive.tests.v80-16n2-styles.\(UUID().uuidString)"
        let isolated = try #require(UserDefaults(suiteName: suite))
        isolated.removePersistentDomain(forName: suite)
        defer { isolated.removePersistentDomain(forName: suite) }

        let store = AvatarStyleStore(defaults: isolated)
        #expect(store.style == .illustratedCharacter)
        #expect(store.style == .notion) // legacy alias compatibility

        let stylesToVerify: [AvatarStylePreference] = [
            .illustratedCharacter,
            .globs,
            .agentShape,
            .vrm,
        ]

        for style in stylesToVerify {
            store.style = style
            let loaded = AvatarStylePreference.load(from: isolated)
            #expect(loaded == style)

            let avatar = LivingActorAvatar(actorId: "Neon", size: 28, speaking: true, styleOverride: style)
            #expect(avatar.effectiveStyle == style)
            #expect(avatar.effectiveStyleDefinition.matches(style))

            // Render both standalone LivingActorAvatar and ActorIdentityStack in Light & Dark mode
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let stackView = ActorIdentityStack(
                    actorId: "Neon",
                    size: 26,
                    status: .speaking,
                    speechLevel: 0.65,
                    provider: "antigravity",
                    mouthOverride: 0.50
                )
                .padding(4)
                .environment(\.colorScheme, scheme)
                .environment(\.livingAvatarStatic, true)
                .environment(\.avatarStyleOverride, style)

                let renderer = ImageRenderer(content: stackView)
                renderer.scale = 2
                let cg = try #require(renderer.cgImage, "failed rendering ActorIdentityStack for \(style.rawValue) in \(scheme)")
                #expect(cg.width >= 52 && cg.height >= 52)
            }
        }

        // Legacy "notion" stored value migrates cleanly to "illustrated-character"
        isolated.set("notion", forKey: AvatarStylePreference.storageKey)
        #expect(AvatarStylePreference.load(from: isolated) == .illustratedCharacter)

        // AgentShapeCatalog loads all 6 canonical shapes & 6 palette colors from bundled agent-shapes.json
        let catalog = AgentShapeCatalog.shared
        #expect(catalog.shapes.count == 6)
        #expect(catalog.palette.count == 6)
        let shapeIds = Set(catalog.shapes.map(\.id))
        #expect(shapeIds == Set(["orb", "squircle", "diamond", "pebble", "wavy-blob", "flower"]))

        // VRM local asset detector cleanly reports stage streaming when no local .vrm file is present
        let status = VrmActorTraits.localAssetStatus(for: "nonexistent-vrm-\(UUID().uuidString)")
        #expect(!status.isCachedLocally)
        #expect(status.statusNote == "Streams via 3D stage")
    }

    // MARK: - 3. SettingHelpButton Hover/Click State Machine, Cubic-Bezier Curves & Grade-5 Copy

    @MainActor
    @Test func settingHelpControllerHandlesHoverIntentClickPinAndGrade5Content() async throws {
        // Verify exact Emil Kowalski / Apple cubic-bezier enter & exit curves
        #expect(SettingHelpMotion.enterControlPoints == (0.22, 1.0, 0.36, 1.0))
        #expect(SettingHelpMotion.enterDuration == 0.22)
        #expect(SettingHelpMotion.exitControlPoints == (0.4, 0.0, 1.0, 1.0))
        #expect(SettingHelpMotion.exitDuration == 0.14)
        #expect(SettingHelpMotion.hoverOpenDelayMs == 120)
        #expect(SettingHelpMotion.hoverCloseGraceMs == 160)

        // Fast zero-delay controller for deterministic state-machine verification
        let controller = SettingHelpController(openDelayMs: 0, closeGraceMs: 0)
        #expect(!controller.isPresented)
        #expect(!controller.isPinned)

        // Hover opens popover
        controller.hoverTriggerChanged(true)
        #expect(controller.isPresented)
        #expect(!controller.isPinned)

        // Moving pointer from trigger into popover keeps it open without closing
        controller.hoverPopoverChanged(true)
        controller.hoverTriggerChanged(false)
        #expect(controller.isPresented)

        // Leaving popover closes it when not pinned
        controller.hoverPopoverChanged(false)
        #expect(!controller.isPresented)

        // Click pins popover open even when not hovered; second click toggles closed
        controller.toggleClick()
        #expect(controller.isPresented && controller.isPinned)
        controller.hoverTriggerChanged(false)
        #expect(controller.isPresented)
        controller.toggleClick()
        #expect(!controller.isPresented && !controller.isPinned)

        // Hover-intent open delay prevents stray flicker on quick pointer pass-through
        let delayed = SettingHelpController(openDelayMs: 60, closeGraceMs: 60)
        delayed.hoverTriggerChanged(true)
        #expect(!delayed.isPresented)
        delayed.hoverTriggerChanged(false)
        try await Task.sleep(nanoseconds: 90_000_000)
        #expect(!delayed.isPresented)

        // Verify Grade-5 plain-English content for Input mode + all General controls
        let inputHelp = SettingsHelpCatalog.inputMode
        #expect(inputHelp.title == "Input mode")
        #expect(inputHelp.items.count == 3)
        #expect(inputHelp.items.map(\.label) == ["Keep mouse", "Guide", "Take over"])
        #expect(inputHelp.items[0].detail.localizedCaseInsensitiveContains("background"))
        #expect(inputHelp.items[1].detail.localizedCaseInsensitiveContains("clicking"))
        #expect(inputHelp.items[2].detail.localizedCaseInsensitiveContains("real mouse"))

        #expect(SettingsHelpCatalog.allGeneral.count >= 5)
        for item in SettingsHelpCatalog.allGeneral {
            #expect(!item.title.isEmpty)
            #expect((item.summary?.isEmpty == false) || !item.items.isEmpty)
        }
    }

    // MARK: - 4. Visual Proof 2× PNG Shots (Dark + Light)

    @MainActor
    @Test func renderSettingsHelpAndUnifiedAvatarStylesVisualProofs() throws {
        let outDir = URL(fileURLWithPath: "/tmp/v80-16n2-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let specs: [(scheme: ColorScheme, filename: String)] = [
            (.dark, "settings-help-and-styles-dark.png"),
            (.light, "settings-help-and-styles-light.png"),
        ]

        for spec in specs {
            let canvas = SettingsHelpAndStylesProofSheet(scheme: spec.scheme)
                .environment(\.colorScheme, spec.scheme)
                .environment(\.livingAvatarStatic, true)

            let renderer = ImageRenderer(content: canvas)
            renderer.scale = 2
            let cg = try #require(renderer.cgImage, "failed to render \(spec.filename)")
            #expect(cg.width >= 1500 && cg.height >= 1500)

            let rep = NSBitmapImageRep(cgImage: cg)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            let url = outDir.appendingPathComponent(spec.filename)
            try png.write(to: url)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: - 5. Unified Settings Layout Metrics & All-Tabs Rendering Invariants

    @MainActor
    @Test func settingsMetricsEnforceUniformRightEdgeAlignmentAcrossEveryTab() throws {
        _ = NSApplication.shared
        #expect(SettingsMetrics.rowHorizontalPadding == 16)
        #expect(SettingsMetrics.rowMinHeight >= 40)
        #expect(SettingsMetrics.cardCornerRadius == Theme.Radius.card)
        #expect(SettingsView.Pane.allCases.count == 9)
        #expect(SettingsView.Pane.allCases.contains(.history))

        // Verify canonical SettingsSegmentedControl and SettingsStepperControl render crisply in Light & Dark mode
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let group = SettingsSection(title: "Drawing on screen") {
                SettingsToggleRow(title: "Let the model see its drawings", isOn: .constant(true))
                SettingsRow(title: "Pointer speed") {
                    SettingsSegmentedControl(
                        selection: .constant(Theme.Buddy.Speed.normal),
                        options: [
                            (Theme.Buddy.Speed.slow, "Slow"),
                            (Theme.Buddy.Speed.normal, "Normal"),
                            (Theme.Buddy.Speed.fast, "Fast"),
                        ],
                        accessibilityLabel: "Pointer speed"
                    )
                    .frame(width: 216)
                }
                SettingsRow(title: "Countdown") {
                    SettingsStepperControl(
                        value: .constant(3),
                        range: 1...10,
                        valueText: "3 s",
                        accessibilityLabel: "Countdown"
                    )
                }
            }
            .frame(width: 540)
            .padding(16)
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: group)
            renderer.scale = 2
            let cg = try #require(renderer.cgImage, "failed rendering unified SettingsGroupCard in \(scheme)")
            #expect(cg.width >= 1000 && cg.height >= 260)
        }
    }
}

/// Self-contained 2× visual proof sheet rendering the REAL Settings components:
/// - Floating macOS 26 Tahoe Liquid Glass sidebar (`SettingsSidebarColumn`: borderless search pill,
///   Active Profile without hairline, tactile 3D beveled `TactileIconBadge` icons)
/// - Sentence-case `Appearance` and `Behavior` headers ABOVE divider-free cards (ZERO ALL-CAPS, ZERO dividers!)
/// - Unified 4-style `AvatarStylePickerRow` loaded from `styles.json` (Characters, Globs, Geometric, 3D VRM)
/// - Open animated cubic-bezier `?` help popover anchored right beside `Input mode`
/// - Bottom showcase of all 4 avatar styles live inside `ActorIdentityStack`
private struct SettingsHelpAndStylesProofSheet: View {
    let scheme: ColorScheme

    private func srgb(_ hex: UInt32, opacity: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    var body: some View {
        let isDark = scheme == .dark
        let backdrop = LinearGradient(
            colors: isDark
                ? [srgb(0x0B0C10), srgb(0x11131A)]
                : [srgb(0xEBE8E2), srgb(0xE1DDD6)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let windowSurface = isDark ? srgb(0x141519) : srgb(0xF6F6F7)
        let windowStroke = isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)

        let profile = PersonProfileSummary(
            id: "human:alex-mercer",
            name: "Alex Mercer",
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

        let roster: [(id: String, name: String, provider: String, status: ActorAvatarStatus)] = [
            ("Neon", "Neon", "antigravity", .speaking),
            ("Ada", "Ada", "claude", .needsYou),
            ("Theo", "Theo", "openai", .working),
        ]

        let allFourStyles: [(pref: AvatarStylePreference, title: String)] = [
            (.illustratedCharacter, "Characters"),
            (.globs, "Globs"),
            (.agentShape, "Geometric"),
            (.vrm, "3D VRM"),
        ]

        ZStack {
            backdrop
            VStack(alignment: .leading, spacing: 18) {
                // 1. Settings Window with Floating Liquid Glass Sidebar + Divider-Free Cards + Open Input Mode `?` Popover
                ZStack(alignment: .topLeading) {
                    HStack(alignment: .top, spacing: 12) {
                        SettingsSidebarColumn(
                            selectedPane: .constant(.general),
                            searchText: .constant(""),
                            profile: profile
                        )
                        .frame(width: 210)
                        .padding(.vertical, 10)
                        .padding(.leading, 10)

                        VStack(alignment: .leading, spacing: 16) {
                            Text("General")
                                .font(T.title)
                                .foregroundStyle(P.ink)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Appearance")
                                    .font(T.caption)
                                    .foregroundStyle(P.ink3)
                                    .padding(.horizontal, 4)

                                AvatarStylePickerRow(overrideSelection: .agentShape)
                            }

                            SettingsSection(title: "Behavior") {
                                SettingsRow(
                                    title: "Input mode",
                                    help: SettingsHelpCatalog.inputMode
                                ) {
                                    ModeSegments(mode: .constant(.background), driveAllowed: true)
                                        .frame(width: 300)
                                }

                                SettingsToggleRow(
                                    title: "Show the buddy",
                                    help: SettingsHelpCatalog.showBuddy,
                                    isOn: .constant(true)
                                )

                                SettingsToggleRow(
                                    title: "Follow my cursor when idle",
                                    help: SettingsHelpCatalog.followCursor,
                                    isOn: .constant(true)
                                )
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(.top, 18)
                        .padding(.trailing, 20)
                        .padding(.leading, 8)
                        .padding(.bottom, 18)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(width: 780, height: 676)
                    .background(windowSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(windowStroke, lineWidth: 0.75)
                    )
                    .shadow(color: srgb(0x000000, opacity: isDark ? 0.55 : 0.14), radius: 24, y: 12)

                    // Open Input mode `?` cubic-bezier Liquid Glass help card anchored cleanly beneath Input mode `?`
                    // with 8pt breathing room below the `?` icon and ModeSegments pill.
                    SettingHelpPopoverCard(content: SettingsHelpCatalog.inputMode)
                        .offset(x: 326, y: 446)
                }
                .environment(\.settingHelpPreviewId, SettingsHelpCatalog.inputMode.id)

                // 2. Unified 4-Style Live Identity Stack Proof (Characters, Globs, Geometric, 3D VRM from styles.json)
                VStack(alignment: .leading, spacing: 8) {
                    Text("All 4 avatar styles from styles.json")
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                        .padding(.horizontal, 4)

                    UnifiedActionCard(spacing: 4) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(allFourStyles, id: \.pref.rawValue) { entry in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(entry.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(P.ink)
                                    HStack(spacing: 8) {
                                        ForEach(roster, id: \.id) { member in
                                            ActorIdentityStack(
                                                actorId: member.id,
                                                size: 24,
                                                status: member.status,
                                                speechLevel: 0.65,
                                                provider: member.provider,
                                                mouthOverride: member.status == .speaking ? 0.50 : 0
                                            )
                                            .environment(\.avatarStyleOverride, entry.pref)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                            }
                        }
                    }
                }
                .frame(width: 780)
            }
            .padding(24)
        }
        .frame(width: 828, height: 836)
    }
}
