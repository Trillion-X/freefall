import AppKit
import Carbon
import Combine
import XdiveClient
import XdiveCore
import SwiftUI

// Freefall: menu-bar app. The Drop lives on screen; this shell is the quiet
// utility around it (popover, onboarding, settings, history).
//
//   xdive.app                      normal launch
//   FreefallApp --shot popover|onboarding|settings|history [--theme light|dark] [--frame-file PATH]
//                                     render one window with sample data for screenshots
//                                     (no brain connection, no microphone, no prompts)
//   Freefall --self-test DIR          onboarding to the Demo model and a dry run with the
//                                     app's own brain, settings isolated (see SelfTest.swift)
//   FreefallApp --render-onboarding DIR
//                                     every onboarding screen to PNG (ImageRenderer, light
//                                     and dark); needs no visible screen

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let state = AppState.shared
    var statusItem: NSStatusItem?
    let popover = NSPopover()
    var windows: [String: NSWindow] = [:]
    var hotkey: Hotkey?
    var stopHotkey: Hotkey?
    var openHotkey: Hotkey?
    /// The command box as a floating window, when the menu-bar icon cannot hold the popover.
    var commandPanel: NSPanel?
    private var indicatorObserver: AnyCancellable?
    /// Built-in updates (design: src/freefall/update.py): nothing is asked until the user clicks
    /// "Check for Updates…" or turns on the daily check.
    var updates: UpdateController?
    let updateItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    let listenItem = NSMenuItem(title: "Pause listening", action: nil, keyEquivalent: "")

    /// An accessory app shows no menu bar, but AppKit still finds the editing shortcuts
    /// (Cmd+V, Cmd+C, Cmd+A, Cmd+Z) through the main menu's key equivalents. Without one,
    /// nothing sends them to the focused field, so a key could not be pasted.
    /// Pause listening / Resume listening: the same row the voice and the brain write (ClientSession.setMicPaused).
    @objc func toggleListening() {
        guard let session = state.session else { return }
        session.setMicPaused(!session.micPaused)
        listenItem.title = session.micPaused ? "Resume listening" : "Pause listening"
    }

    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        updateItem.target = updates
        updateItem.action = #selector(UpdateController.menuAction)
        appMenu.addItem(updateItem)
        listenItem.target = self
        listenItem.action = #selector(toggleListening)
        appMenu.addItem(listenItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit xdive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Move legacy ~/.freefall and Freefall Application Support/Logs folders once on upgrade (V58).
        XdiveDataMove.migrateHomeDirs()
        // Apps a crashed or killed run asked for their accessibility tree go back first.
        try? FileManager.default.createDirectory(at: UpdateController.profile, withIntermediateDirectories: true)
        SecureFieldMask.manualStateFile = UpdateController.profile.appendingPathComponent("manual-accessibility.json")
        SecureFieldMask.restoreAfterCrash()
        let u = UpdateController(state: state)
        u.changed = { [weak self] in self?.refreshUpdateItem() }
        state.openUpdate = { [weak self, weak u] in
            self?.popover.performClose(nil)
            u?.menuAction()
        }
        updates = u
        installMenu()
        u.start()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image(running: false)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.setAccessibilityLabel("xdive")
        statusItem = item

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        state.overlay.model.visible = state.showBuddy
        state.overlay.model.followPointer = state.followCursor
        state.overlay.show()
        indicatorObserver = state.$status.combineLatest(state.$live, state.$captureMode, state.$privateApp)
            .combineLatest(state.$label, state.$listening)
            .sink { [weak self] _ in
                // Published emits before the properties are set.
                DispatchQueue.main.async { self?.refreshIndicator() }
            }
        state.showDisclosure = { [weak self] in
            guard let self, self.windows["onboarding"]?.isVisible != true else { return }
            self.show("disclosure")
        }

        state.runOnboarding = { [weak self] in self?.rerunOnboarding() }
        state.openInteractiveGuide = { [weak self] in self?.openInteractiveGuide() }
        state.shortcutsChanged = { [weak self] in self?.registerShortcuts() }
        registerShortcuts()
        // Hands-free opens the microphone again when the Mac wakes or its default microphone changes (AirPods in or out).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in self?.state.microphoneMayWorkAgain()
        }
        DefaultMicrophoneWatch.start { [weak self] in self?.state.microphoneMayWorkAgain() }
        state.recordStatus()  // what `xdive-client doctor` reports for this app, not for a terminal
        // Look for a signed-in Codex CLI up front, so a user on the Demo model
        // or without a key is offered the ChatGPT plan without opening Settings.
        // A provider the user never chose is the first model that works here
        // (ModelChoice.firstWorking); the slow checks finish before connecting.
        if !state.onboarded {
            state.pickFirstModel {}
            show("onboarding")
        } else {
            state.pickFirstModel { [weak self] in
                guard let self else { return }
                if self.state.modelOffer != nil, self.state.chatgptSignIn == .unchecked { self.state.checkChatGPTPlan() }
                self.state.connect()
            }
        }
    }

    /// Settings > General > Run onboarding again: a fresh flow from the welcome.
    /// The consent already given stays; the disclosure page asks again only for a new company.
    func rerunOnboarding() {
        windows["settings"]?.close()
        windows["onboarding"]?.close()
        windows["onboarding"] = nil
        show("onboarding")
    }

    /// Opening Freefall again (Dock, Finder, Spotlight) opens the command box,
    /// so it is reachable even when the menu-bar icon hides behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !state.onboarded { show("onboarding") } else { openCommandBox() }
        return false
    }

    /// The command box: the popover under the menu-bar icon when the icon is
    /// on screen and clear of the notch, else a floating window (CommandBox).
    func openCommandBox() {
        NSApp.activate(ignoringOtherApps: true)
        showCommandBox()
    }

    /// The menu-bar click and the open shortcut both come here. The popover
    /// is sized for the screen of the icon before it is shown, and checked
    /// once shown: if any of it is outside that screen's visible frame
    /// (under the menu bar, behind the notch, past an edge), the floating
    /// window opens on that screen instead (public #1007, #854).
    func showCommandBox() {
        guard !popover.isShown else { return }
        if let p = commandPanel, p.isVisible {  // already open, maybe because the popover did not fit
            p.makeKeyAndOrderFront(nil)
            return
        }
        guard commandBoxPresentation == .popover, let b = statusItem?.button, let screen = b.window?.screen else {
            showCommandPanel()
            return
        }
        commandPanel?.close()
        let controller = commandView(on: screen).makeController()
        popover.contentSize = NSSize(width: PopoverView.fixedWidth, height: controller.preferredContentSize.height)
        popover.appearance = NSApp.effectiveAppearance
        popover.contentViewController = controller
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }

    func commandView(on screen: NSScreen) -> PopoverView {
        PopoverView(state: state, openSettings: { [weak self] in self?.show("settings") },
                    openHistory: { [weak self] in self?.show("history") },
                    openGuide: { [weak self] in self?.openInteractiveGuide() },
                    maximumHeight: CommandBox.maxHeight(visibleFrame: screen.visibleFrame))
    }

    /// Watches the shown popover's window; AppKit can move or grow it after
    /// it opens (the opening animation, content that grows).
    private var popoverWatch: [NSObjectProtocol] = []

    func popoverDidShow(_ notification: Notification) {
        // Check initial placement once when opened; never teleport an already-open
        // popover into a second floating window below the notch when the user expands
        // its inline controls drawer.
        keepPopoverOnScreen()
    }

    func popoverDidClose(_ notification: Notification) {
        popoverWatch.forEach(NotificationCenter.default.removeObserver)
        popoverWatch = []
    }

    /// The popover's content (the box under its arrow) must lie inside the
    /// visible frame of its screen on initial open; otherwise it gives way to
    /// the floating window there. Uses 16 pt top tolerance for AppKit's popover
    /// arrow/shadow so a valid menu-bar popover never false-teleports.
    func keepPopoverOnScreen() {
        guard popover.isShown, let v = popover.contentViewController?.view, let w = v.window,
              let screen = w.screen ?? statusItem?.button?.window?.screen else { return }
        let content = w.convertToScreen(v.convert(v.bounds, to: nil))
        if CommandBox.fits(content, in: screen.visibleFrame, tolerance: 16) { return }
        popover.performClose(nil)
        showCommandPanel(on: screen)
    }

    /// macOS acts on this shortcut itself: an input-source shortcut
    /// (symbolic hotkeys 60 and 61) with more than one keyboard input source.
    func systemHolds(_ s: Shortcut) -> Bool {
        SystemShortcuts.holds(s, symbolicHotKeys: AppState.symbolicHotKeys, keyboardSources: AppState.keyboardSources)
    }

    var commandBoxPresentation: CommandBox.Presentation {
        guard let b = statusItem?.button, let w = b.window else { return .floating }
        let frame = w.convertToScreen(b.convert(b.bounds, to: nil))
        let screen = w.screen
        let notch = screen.flatMap { CommandBox.notch(leftArea: $0.auxiliaryTopLeftArea, rightArea: $0.auxiliaryTopRightArea) }
        return CommandBox.presentation(button: frame, visible: w.occlusionState.contains(.visible),
                                       screen: screen?.frame, notch: notch)
    }

    /// Keeps the floating window inside its screen's visible frame as its
    /// content grows (an NSWindow grows up from its bottom edge); removed
    /// when the window closes.
    private var panelWatch: [NSObjectProtocol] = []

    /// The floating command box, on `screen` or else the screen the pointer
    /// is on, sized for it and placed inside its visible frame. Freefall is
    /// made the active app first, so typing and Esc go to the box even when
    /// it opens from a menu-bar click (or the popover fallback) while
    /// another app is in front.
    func showCommandPanel(on screen: NSScreen? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        popover.performClose(nil)
        if let p = commandPanel, p.isVisible, screen == nil || p.screen == screen {
            p.makeKeyAndOrderFront(nil)
            return
        }
        commandPanel?.close()
        let screens = NSScreen.screens
        let pointer = CommandBox.visibleFrame(at: NSEvent.mouseLocation, screens: screens.map { ($0.frame, $0.visibleFrame) })
        guard let screen = screen ?? screens.first(where: { $0.visibleFrame == pointer }) ?? NSScreen.main else { return }
        let host = NSHostingController(rootView: commandView(on: screen).background(P.surface))
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)  // placed from its real size, as the popover
        let p = NSPanel(contentViewController: host)
        p.styleMask = [.titled, .closable, .fullSizeContentView]
        p.title = "xdive"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.setAccessibilityLabel("xdive command box")
        p.setFrameOrigin(CommandBox.floatingOrigin(size: p.frame.size, visibleFrame: screen.visibleFrame))
        stopPanelWatch()
        let center = NotificationCenter.default
        panelWatch = [
            center.addObserver(forName: NSWindow.didResizeNotification, object: p, queue: .main) { [weak p] _ in
                MainActor.assumeIsolated {
                    guard let p else { return }
                    let inside = CommandBox.clamped(p.frame, to: (p.screen ?? screen).visibleFrame)
                    if inside != p.frame { p.setFrame(inside, display: true) }
                }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    // Only this window's close: a replaced window's close must not drop the new one's watch.
                    guard let self, (note.object as? NSWindow) === self.commandPanel else { return }
                    self.stopPanelWatch()
                }
            },
        ]
        commandPanel = p
        p.makeKeyAndOrderFront(nil)
    }

    func stopPanelWatch() {
        panelWatch.forEach(NotificationCenter.default.removeObserver)
        panelWatch = []
    }

    /// Talk (hold), open the command box, and the optional extra stop
    /// shortcut, from Settings. Esc twice is separate (the input tap) and always on.
    func registerShortcuts() {
        hotkey = nil
        stopHotkey = nil
        openHotkey = nil
        var taken: [String] = []
        let talk = state.companion.talk
        refreshIndicator()  // the tooltip names the chosen talk shortcut
        let h = Hotkey(id: 1, shortcut: talk,
                       down: { [weak self] in self?.state.talk(.keyDown) },
                       up: { [weak self] in self?.state.talk(.keyUp) },
                       cancel: { [weak self] in self?.state.cancelListening() })
        if h.registered { hotkey = h } else { taken.append(talk.display) }
        if let stop = state.companion.stop {
            let s = Hotkey(id: 2, shortcut: stop,
                           down: { [weak self] in self?.state.stop() }, up: {})
            if s.registered { stopHotkey = s } else { taken.append(stop.display) }
        }
        // The open shortcut: refused when it is the talk or stop shortcut, or
        // one macOS holds itself; said so in Settings and onboarding.
        let c = state.companion
        var openProblem = CommandBox.openShortcutProblem(open: c.open, talk: c.talk, stop: c.stop,
                                                         systemHeld: c.open.map(systemHolds) ?? false)
        if let open = c.open, openProblem == nil {
            let o = Hotkey(id: 3, shortcut: open,
                           down: { [weak self] in self?.openCommandBox() }, up: {})
            if o.registered {
                openHotkey = o
            } else {
                openProblem = CommandBox.openShortcutProblem(open: open, talk: c.talk, stop: c.stop,
                                                             systemHeld: false, registered: false)
            }
        }
        state.openShortcutNote = openProblem
        let held = systemHolds(talk)
        state.shortcutNote = !taken.isEmpty
            ? "\(taken.joined(separator: " and ")) is already used by another app. Pick another shortcut."
            : (held ? SystemShortcuts.note(talk) : nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        state.session?.close()
        state.cancelChatGPTSignIn?()  // a `codex login` still waiting stops with the app
        state.brain.stop()  // only stops a brain this app started
        SecureFieldMask.restoreManualAccessibility()  // Electron apps and browsers go back as they were
    }

    /// Icon-only menu-bar indicator: clean visual state (template Drop when idle,
    /// color status dot when listening/acting/waiting/unreachable) with zero text
    /// clutter. Full sending details stay in the tooltip and accessibility label.
    func refreshIndicator() {
        guard let item = statusItem, let b = item.button else { return }
        let activity = state.menuBarActivity
        item.length = NSStatusItem.squareLength
        b.title = ""
        b.imagePosition = .imageOnly
        b.image = StatusIcon.image(activity: activity, status: state.status)
        let label = activity.displayLabel
        let word = label == .idle ? "" : ", \(label.word)"
        if state.status == .connected {
            b.toolTip = "\(state.sendingText). Hold \(state.companion.talk.display) to talk."
            b.setAccessibilityLabel("xdive\(word). \(state.sendingText)")
        } else {
            b.toolTip = "xdive: hold \(state.companion.talk.display) to talk. Not sending anything."
            b.setAccessibilityLabel("xdive\(word)")
        }
    }

    @objc func togglePopover() {
        guard let b = statusItem?.button else { return }
        if let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            popover.performClose(nil)
            statusMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else if let p = commandPanel, p.isVisible {
            p.close()
        } else {
            showCommandBox()
        }
    }

    /// Right-click (or Control-click) on the menu-bar icon.
    func statusMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        if state.liveWatchURL != nil {
            let watch = NSMenuItem(title: "Watch live", action: #selector(openWatchLive), keyEquivalent: "")
            watch.target = self
            m.addItem(watch)
            m.addItem(.separator())
        }
        if let u = updates {
            let check = NSMenuItem(title: u.menuTitle, action: #selector(UpdateController.menuAction), keyEquivalent: "")
            check.target = u
            check.isEnabled = u.menuEnabled
            m.addItem(check)
            if let old = u.installer.rollbackVersion {
                let back = NSMenuItem(title: "Go back to xdive \(old)…", action: #selector(UpdateController.rollbackAction),
                                      keyEquivalent: "")
                back.target = u
                m.addItem(back)
            }
            m.addItem(.separator())
        }
        m.addItem(talkModeMenu())
        if !state.voices.isEmpty { m.addItem(agentVoicesMenu()) }
        m.addItem(.separator())
        let guide = NSMenuItem(title: "Interactive Guide…", action: #selector(openInteractiveGuide), keyEquivalent: "")
        guide.target = self
        m.addItem(guide)
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settings.target = self
        m.addItem(settings)
        m.addItem(withTitle: "Quit xdive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }

    @objc func openSettingsWindow() { show("settings") }

    /// Active brain control socket path, reading the live bound port first,
    /// then the configured `brainURL` port, falling back to 8765 only when unset.
    static func controlSocketPath(listeningPort: Int?, brainURL: String,
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let port = listeningPort ?? BrainLaunch.sessionURL(brainURL)?.port ?? 8765
        return home.appendingPathComponent(".xdive/control-\(port).sock").path
    }

    /// Returnable, self-demonstrating interactive guide powered by canonical tools/guided-tours.
    @objc func openInteractiveGuide() {
        popover.performClose(nil)
        commandPanel?.orderOut(nil)
        let sockPath = Self.controlSocketPath(listeningPort: state.brain.listeningPort, brainURL: state.brainURL)
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return }
            defer { Darwin.close(fd) }
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
            _ = sockPath.withCString { cstr in
                withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                        strncpy(dst, cstr, maxLen - 1)
                    }
                }
            }
            let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let ok = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                    Darwin.connect(fd, sptr, addrLen)
                }
            }
            guard ok == 0 else { return }
            let payload = "{\"op\":\"tour\",\"action\":\"start\",\"tour_id\":\"xdive-quickstart\",\"demonstrate\":true}\n"
            _ = payload.withCString { cstr in
                Darwin.send(fd, cstr, strlen(cstr), 0)
            }
        }
    }

    /// "Watch live": the live-watch page of the newest running job, in the default browser (this Mac only).
    @objc func openWatchLive() {
        guard let text = state.liveWatchURL, let url = URL(string: text) else { return }
        NSWorkspace.shared.open(url)
    }

    /// "Talk": one item per talk-mode row, the one in use checked.
    func talkModeMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "Talk", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for mode in state.talkModes {
            let choice = NSMenuItem(title: mode.name, action: #selector(pickTalkMode(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = mode.id
            choice.state = mode.id == state.talkMode.id ? .on : .off
            menu.addItem(choice)
        }
        item.submenu = menu
        return item
    }

    /// "Voices": each agent (Freefall itself and every agent connected or remembered), each with every voice the
    /// brain's voice server speaks in, the agent's own checked. The voices are the server's rows, never a list here.
    func agentVoicesMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "Voices", action: nil, keyEquivalent: "")
        let agents = NSMenu()
        agents.autoenablesItems = false
        for agent in state.agentsWithVoices {
            let seat = state.seatsByAgent[agent]
            let current = seat?.voice ?? state.voice(of: agent)
            let shown = seat?.name ?? agent
            let label = state.voices.first { $0.id == current }?.label
            let agentItem = NSMenuItem(title: label.map { "\(shown): \($0)" } ?? shown, action: nil, keyEquivalent: "")
            let choices = NSMenu()
            choices.autoenablesItems = false
            if let seat {
                let rename = NSMenuItem(title: "Name…", action: #selector(renameSeat(_:)), keyEquivalent: "")
                rename.target = self
                rename.representedObject = seat
                choices.addItem(rename)
                choices.addItem(.separator())
            }
            for voice in state.voices {
                let choice = NSMenuItem(title: voice.label, action: seat == nil ? #selector(pickAgentVoice(_:)) : #selector(pickSeatVoice(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = seat.map { [$0.key, voice.id] } ?? [agent, voice.id]
                choice.state = voice.id == current ? .on : .off
                choices.addItem(choice)
            }
            agentItem.submenu = choices
            agents.addItem(agentItem)
        }
        item.submenu = agents
        return item
    }

    @objc func pickAgentVoice(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? [String], pick.count == 2 else { return }
        state.setVoice(pick[1], of: pick[0])
    }

    /// A seat's voice: saved on the brain's seat (seats.set), so the next line and every later session keep it.
    @objc func pickSeatVoice(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? [String], pick.count == 2 else { return }
        state.session?.setSeat(pick[0], voice: pick[1])
    }

    /// Rename a seat: the name is what the AI says and what the cursor shows (1 to 40 characters).
    @objc func renameSeat(_ sender: NSMenuItem) {
        guard let seat = sender.representedObject as? SeatSeen else { return }
        let alert = NSAlert()
        alert.messageText = "Name for \(seat.name)"
        alert.informativeText = "The name this AI goes by: it is said at its first line and shown by the cursor (1 to 40 characters)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = seat.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            state.session?.setSeat(seat.key, name: field.stringValue)
        }
    }

    @objc func pickTalkMode(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        state.companion.talkMode = id
    }

    /// The app menu's update item follows the update phase (title, progress, enabled).
    func refreshUpdateItem() {
        guard let u = updates else { return }
        updateItem.title = u.menuTitle
        updateItem.isEnabled = u.menuEnabled
    }

    func show(_ name: String) {
        popover.performClose(nil)
        if let w = windows[name] {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = AppWindows.make(name, state: state) { [weak self] in
            self?.windows[name]?.close()
            if name != "disclosure" { self?.state.connect() }  // accepting connects by itself
        }
        w.isReleasedWhenClosed = false
        w.center()
        windows[name] = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum AppWindows {
    static func make(_ name: String, state: AppState, onboardingDone: @escaping () -> Void = {}) -> NSWindow {
        let view: AnyView
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        var title = "xdive"
        switch name {
        case "onboarding":
            // A first run picks up where it left off (a relaunch for Screen
            // Recording); Run onboarding again starts from the agent page.
            let flow = state.onboarded ? OnboardingFlow()
                : OnboardingFlow.resume(saved: state.onboardingResumeStep,
                                        .init(consentCovered: state.disclosureAccepted,
                                              permissionsGranted: PermissionsModel.allGranted))
            view = AnyView(OnboardingView(state: state, flow: flow, finish: onboardingDone))
            style.insert(.fullSizeContentView)
        case "settings":
            view = AnyView(SettingsView(state: state))
            title = "Settings"
            style.insert(.fullSizeContentView)
        case "history":
            view = AnyView(HistoryView(state: state))
            title = "History"
            style.insert(.fullSizeContentView)
        case "disclosure":
            view = AnyView(DisclosureView(state: state, done: onboardingDone))
            title = "What xdive sends"
        default:
            view = AnyView(PopoverView(state: state).background(.regularMaterial))
        }
        let host = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: host)
        w.styleMask = style
        w.title = title
        if name == "onboarding" {
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        }
        if name == "settings" || name == "history" {
            // Quiet chrome like the mock: no visible title, content runs under the bar.
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
        }
        return w
    }
}

/// Menu-bar icon: crisp geometric `xdive` twin-chevron dive-X vector mark
/// (template when idle), with a Trillion `screen-look` semantic status dot
/// while listening, working, waiting, or offline.
enum StatusIcon {
    enum Dot: Equatable {
        case none, active, attention, error

        var color: NSColor? {
            switch self {
            case .none: return nil
            case .active: return NSColor(srgbRed: 1.0, green: 0.1137, blue: 0.1137, alpha: 1)    // `--accent-primary` #FF1D1D
            case .attention: return NSColor(srgbRed: 0.9608, green: 0.6196, blue: 0.0431, alpha: 1) // `--color-warning` #F59E0B
            case .error: return NSColor(srgbRed: 0.7059, green: 0.1373, blue: 0.0941, alpha: 1)   // `--color-error` #B42318
            }
        }
    }

    static func dot(for activity: MenuBarActivity, status: ConnectionStatus) -> Dot {
        switch status {
        case .unreachable: return .error
        case .connecting: return .attention
        case .off: return activity.isActive ? .active : .none
        case .connected:
            switch activity.displayLabel {
            case .listening, .thinking, .working: return .active
            case .waiting, .paused: return .attention
            case .error: return .error
            case .idle, .done: return activity.isActive ? .active : .none
            }
        }
    }

    static func image(activity: MenuBarActivity, status: ConnectionStatus) -> NSImage {
        image(dot: dot(for: activity, status: status))
    }

    static func image(running: Bool) -> NSImage {
        image(dot: running ? .active : .none)
    }

    static func image(dot: Dot) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            let inset: CGFloat = 2.0
            let scale: CGFloat = (18.0 - inset * 2.0) / 24.0
            func pt(_ raw: (CGFloat, CGFloat)) -> NSPoint {
                NSPoint(x: inset + raw.0 * scale, y: inset + raw.1 * scale)
            }
            let glyph = NSBezierPath()
            for polygon in [XdiveLogoShape.upperChevronPoints, XdiveLogoShape.lowerChevronPoints] {
                guard let first = polygon.first else { continue }
                glyph.move(to: pt(first))
                for raw in polygon.dropFirst() {
                    glyph.line(to: pt(raw))
                }
                glyph.close()
            }
            // Template uses black; colored-dot states use dynamic labelColor so the xdive mark
            // stays razor-sharp on both light and dark macOS menu bars.
            (dot == .none ? NSColor.black : NSColor.labelColor).setFill()
            glyph.fill()
            if let dotColor = dot.color {
                dotColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: 13.0, y: 12.8, width: 4.5, height: 4.5)).fill()
            }
            return true
        }
        img.isTemplate = (dot == .none)
        return img
    }
}

/// Global + local `.flagsChanged` (and `.keyDown` interrupt) monitor for
/// modifier-only chords like `⌃⌥` (`Control + Option` hold-to-talk).
/// Carbon `RegisterEventHotKey` requires a non-modifier keyCode, so modifier-only
/// shortcuts are tracked cleanly through `NSEvent` monitors + `ModifierChordDetector`.
final class ModifierChordHotkey {
    private var detector: ModifierChordDetector
    private var monitors: [Any] = []
    private let down: () -> Void
    private let up: () -> Void
    private let cancel: () -> Void
    private(set) var registered = false

    init(modifiers: Set<Shortcut.Modifier>,
         down: @escaping () -> Void,
         up: @escaping () -> Void,
         cancel: @escaping () -> Void = {}) {
        self.detector = ModifierChordDetector(chord: modifiers)
        self.down = down
        self.up = up
        self.cancel = cancel

        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags)
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags)
            return event
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] _ in
            self?.handleKeyDown()
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            self?.handleKeyDown()
            return event
        }) {
            monitors.append(m)
        }
        registered = !monitors.isEmpty
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        if ShortcutRecorder.isRecording {
            if detector.isHeld {
                detector.reset()
                cancel()
            } else {
                detector.reset()
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch detector.flagsChanged(rawFlags: UInt64(flags.rawValue), at: now) {
        case .none: break
        case .down: down()
        case .up: up()
        case .cancel: cancel()
        }
    }

    private func handleKeyDown() {
        guard !ShortcutRecorder.isRecording else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if detector.nonModifierKeyDown(at: now) == .cancel {
            cancel()
        }
    }

    deinit {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }
}

/// Global hotkey with press and release (push to talk): Carbon for key+modifier
/// shortcuts, or `ModifierChordHotkey` for modifier-only chords like `⌃⌥`.
final class Hotkey {
    var ref: EventHotKeyRef?
    var handler: EventHandlerRef?
    var chordHotkey: ModifierChordHotkey?
    let id: UInt32
    let down: () -> Void
    let up: () -> Void
    /// False when another app already registered the same shortcut.
    private(set) var registered = false

    convenience init(id: UInt32, shortcut: Shortcut,
                     down: @escaping () -> Void,
                     up: @escaping () -> Void,
                     cancel: @escaping () -> Void = {}) {
        if shortcut.isModifierOnly {
            self.init(id: id, modifierOnly: shortcut.modifiers, down: down, up: up, cancel: cancel)
        } else {
            self.init(id: id, keyCode: UInt32(shortcut.keyCode), modifiers: shortcut.carbonModifiers, down: down, up: up)
        }
    }

    private init(id: UInt32, modifierOnly modifiers: Set<Shortcut.Modifier>,
                 down: @escaping () -> Void, up: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.id = id
        self.down = down
        self.up = up
        let chord = ModifierChordHotkey(modifiers: modifiers, down: down, up: up, cancel: cancel)
        self.chordHotkey = chord
        self.registered = chord.registered
    }

    init(id: UInt32, keyCode: UInt32, modifiers: UInt32, down: @escaping () -> Void, up: @escaping () -> Void) {
        self.id = id
        self.down = down
        self.up = up
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return OSStatus(eventNotHandledErr) }
            let hk = Unmanaged<Hotkey>.fromOpaque(data).takeUnretainedValue()
            var hid = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hid)
            // Each shortcut has its own handler: pass the others' events on.
            guard hid.id == hk.id else { return OSStatus(eventNotHandledErr) }
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { hk.down() } else { hk.up() }
            return noErr
        }, 2, &types, me, &handler)
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4646_4C4C), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        registered = status == noErr
    }

    deinit {
        chordHotkey = nil
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Entry

let argv = CommandLine.arguments
let app = NSApplication.shared
if let i = argv.firstIndex(of: "--render-onboarding"), i + 1 < argv.count {
    exit(MainActor.assumeIsolated { OnboardingRender.run(to: argv[i + 1]) } ? 0 : 1)
} else if let i = argv.firstIndex(of: "--shot"), i + 1 < argv.count {
    Shots.run(name: argv[i + 1], argv: argv)
} else if let i = argv.firstIndex(of: "--self-test"), i + 1 < argv.count {
    SelfTest.run(outDir: argv[i + 1])
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
