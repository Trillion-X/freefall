import AppKit
import XdiveClient
import XdiveCore
import SwiftUI

/// `FreefallApp --shot NAME`: render one window with sample data so the
/// design can be checked against the mock. No brain, no microphone, no prompts.
enum Shots {
    static var keep: [AnyObject] = []
    static let suite = "ai.xdive.app.shots"

    /// Sample settings go to a throwaway suite. They used to go to the user's
    /// own settings: a shot of the dry-run page left the real install on the
    /// Demo model, which plans and never acts.
    static func isolateSettings(store given: UserDefaults? = nil) {
        guard let store = given ?? UserDefaults(suiteName: suite) else { exit(2) }
        if given == nil { store.removePersistentDomain(forName: suite) }
        AppState.store = store
        HistoryStore.enabled = false
    }

    static func run(name: String, argv: [String]) {
        isolateSettings()
        let app = NSApplication.shared
        let outPath = argv.firstIndex(of: "--out").flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
        app.setActivationPolicy(outPath != nil ? .prohibited : .accessory)
        let isDark = argv.firstIndex(of: "--theme").flatMap { $0 + 1 < argv.count ? argv[$0 + 1] == "dark" : nil } ?? false
        let scheme: ColorScheme = isDark ? .dark : .light
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if argv.contains("--theme") {
            app.appearance = appearance
        }
        let state = sample()

        if let outPath, name == "popover" || name == "popover-demo" || name == "popover-idle" {
            configurePopoverShot(name: name, state: state)
            let cgImage: CGImage? = MainActor.assumeIsolated {
                let canvas = popoverPreviewCanvas(state: state, isDark: isDark)
                    .environment(\.colorScheme, scheme)
                    .environment(\.popoverShotStatic, true)
                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2
                var rendered: CGImage?
                (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
                    rendered = renderer.cgImage
                }
                return rendered
            }
            guard let cgImage,
                  let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
                fputs("failed to render shot \(name)\n", stderr)
                exit(1)
            }
            let url = URL(fileURLWithPath: outPath)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try png.write(to: url)
                print(url.path)
                exit(0)
            } catch {
                fputs("failed to write \(outPath): \(error)\n", stderr)
                exit(1)
            }
        }

        let w: NSWindow
        switch name {
        case "popover", "popover-demo", "popover-idle":
            configurePopoverShot(name: name, state: state)
            let host = NSHostingView(rootView: PopoverView(state: state)
                .background(VisualEffect(material: .popover))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
                .environment(\.colorScheme, scheme))
            let size = host.fittingSize
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = host
        case _ where name == "onboarding" || name.hasPrefix("onboarding-"):
            // onboarding (agent), onboarding-share, -permissions, -voice, -practice (old names still work)
            let step = OnboardingRender.step(named: String(name.dropFirst("onboarding".count).drop { $0 == "-" }))
            w = AppWindows.make("onboarding", state: state)
            w.contentViewController = NSHostingController(rootView: OnboardingView(state: state, flow: .walked(to: step)))
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        default:
            w = AppWindows.make(name, state: state)
        }
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.center()
        w.orderFrontRegardless()
        keep.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let mainH = CGDisplayBounds(CGMainDisplayID()).height
            let f = w.frame
            let s = String(format: "%.0f,%.0f,%.0f,%.0f", f.minX, mainH - f.maxY, f.width, f.height)
            // Window id for `screencapture -l` (captures only this window).
            if let i = argv.firstIndex(of: "--frame-file"), i + 1 < argv.count {
                try? String(w.windowNumber).write(toFile: argv[i + 1], atomically: true, encoding: .utf8)
            }
            print("window \(w.windowNumber) \(s)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        app.run()
    }

    private static func configurePopoverShot(name: String, state: AppState) {
        if name == "popover-demo" {
            state.provider = "Demo"
            state.model = "demo"
            state.status = .off
            state.tasks = []
            state.chatgptSignIn = .chatgpt
            state.keyIsSaved = { _ in false }
        } else if name == "popover-idle" {
            state.label = .idle
            state.tasks = state.tasks.filter { $0.state != "active" }
        }
    }

    private static func srgb(_ hex: UInt32, opacity: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255,
              opacity: opacity)
    }

    /// Liquid Glass preview stage for `--out` PNG renders: soft translucent glass
    /// surface over a subtle light/dark desktop backdrop so contrast and concentric
    /// radii are verified under realistic translucency.
    private static func popoverPreviewCanvas(state: AppState, isDark: Bool) -> some View {
        let backdrop = LinearGradient(
            colors: isDark
                ? [srgb(0x0E121B), srgb(0x171F30), srgb(0x1A1826)]
                : [srgb(0xDCE5F4), srgb(0xEAECEF), srgb(0xF0E2DA)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        let glassFill = LinearGradient(
            colors: isDark
                ? [srgb(0x262933, opacity: 0.78), srgb(0x1B1D25, opacity: 0.84)]
                : [srgb(0xFFFFFF, opacity: 0.74), srgb(0xF4F6FA, opacity: 0.80)],
            startPoint: .top, endPoint: .bottom
        )
        let rim = isDark
            ? Color.white.opacity(0.18)
            : Color.white.opacity(0.85)
        let outerStroke = isDark
            ? Color.black.opacity(0.45)
            : Color.black.opacity(0.10)

        return ZStack {
            backdrop
            // Soft blurred wallpaper color blobs to test glass contrast over colour shifts.
            Circle()
                .fill(isDark ? srgb(0x3A66B8, opacity: 0.22) : srgb(0x6A9BFF, opacity: 0.20))
                .frame(width: 240, height: 240)
                .blur(radius: 48)
                .offset(x: 90, y: -90)
            Circle()
                .fill(isDark ? srgb(0xFF6233, opacity: 0.14) : srgb(0xFF8F61, opacity: 0.16))
                .frame(width: 220, height: 220)
                .blur(radius: 48)
                .offset(x: -100, y: 110)

            PopoverView(state: state)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                        .fill(glassFill)
                )
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                        .strokeBorder(rim, lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                        .stroke(outerStroke, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(isDark ? 0.45 : 0.16), radius: 20, y: 10)
                .shadow(color: .black.opacity(isDark ? 0.25 : 0.06), radius: 2, y: 1)
                .padding(28)
        }
        .fixedSize()
    }

    /// Sample tasks shaped like the design mock. Never saved to disk.
    static func sample() -> AppState {
        let s = AppState.shared
        s.keyIsSaved = { _ in true }  // the sample has a working model: no Keychain read, no offer
        s.provider = "OpenAI"
        s.model = "gpt-6-luna"
        s.chatgptSignIn = .missing  // and the Codex CLI is never run for a shot
        s.status = .connected
        s.label = .waiting
        s.mode = .background
        let now = Date()
        func step(_ id: String, _ line: String, _ text: String, _ st: Step.Status, _ c: [Double], waited: Double? = nil) -> Step {
            var x = Step(id: id, line: line, text: text, status: st)
            if c.count == 6 { (x.see, x.send, x.think, x.act, x.app, x.check) = (c[0], c[1], c[2], c[3], c[4], c[5]) }
            x.waitedMs = waited
            return x
        }
        var current = TaskRecord(id: "9", title: "Search for Jev", state: "active", started: now.addingTimeInterval(-6), mode: "background")
        current.steps = [
            step("c1", "say \"search for Jev\"", "Heard \"search for Jev\"", .done, [120, 60, 520, 40, 80, 80]),
            step("c2", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 60, 210, 130]),
            step("c3", "type \"Jev\"", "Typed \"Jev\"", .done, [80, 40, 430, 90, 120, 80]),
            step("c4", "click 852 116", "Press Search", .waiting, []),
            step("c5", "done \"Check the results\"", "Check the results", .todo, []),
        ]
        var t1 = TaskRecord(id: "8", title: "Search for Jev", state: "done", started: now.addingTimeInterval(-600), ended: now.addingTimeInterval(-591.6), mode: "background",
                            notes: ["Typed Jev in Directory and pressed Search after the 3 s confirm. One result, Jev Lindqvist."])
        t1.steps = [
            step("a1", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 120, 180, 100]),
            step("a2", "type \"Jev\"", "Typed into the field", .done, [80, 40, 430, 90, 120, 80]),
            step("a3", "click 852 116", "Pressed Search", .done, [90, 40, 410, 3260, 120, 100], waited: 3000),
            step("a4", "check \"Results for Jev\"", "Confirmed one result", .done, [60, 30, 300, 0, 0, 70]),
        ]
        let t2 = TaskRecord(id: "7", title: "Rename the Q4 deck in Finder", state: "done", started: now.addingTimeInterval(-7200), ended: now.addingTimeInterval(-7186), mode: "background")
        let t3 = TaskRecord(id: "6", title: "Find the Kitehouse invoice in Mail", state: "done", started: now.addingTimeInterval(-14400), ended: now.addingTimeInterval(-14378), mode: "dry-run")
        let t4 = TaskRecord(id: "5", title: "Book Thursday 3 pm with Sam", state: "stopped", started: now.addingTimeInterval(-90000), ended: now.addingTimeInterval(-89991), mode: "background")
        s.tasks = [current, t1, t2, t3, t4]
        s.actors = [
            ActorSeen(id: "ai:a", name: "Ada", voice: "af_heart", working_on: "Cutting the forehand edit", speaking: true),
            ActorSeen(id: "ai:b", name: "Theo", voice: "am_adam", working_on: "Moving the Elestio database", speaking: false),
            ActorSeen(id: "ai:c", name: "Mina", voice: "bf_emma", working_on: nil, speaking: false),
        ] + (1...24).map { i in
            ActorSeen(id: "actor:claude:hist-\(i)", name: i.isMultiple(of: 2) ? "Claude Code in pf-work" : "Claude Code in brianakhtar",
                      voice: nil, working_on: "Historical transcript snippet #\(i)", speaking: false)
        }
        return s
    }
}

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
