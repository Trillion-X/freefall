import AppKit
import XdiveClient
import Testing
@testable import XdiveApp

@Test func connectedRestingLabelWithClosedMicShowsIdleTemplate() {
    let activity = MenuBarActivity(label: BuddyState(label: "Listening"), microphoneOpen: false)
    #expect(activity.displayLabel == .idle)
    #expect(!activity.isActive)
    #expect(StatusIcon.image(running: activity.isActive).isTemplate)
    #expect(StatusIcon.dot(for: activity, status: .connected) == .none)
}

@Test(arguments: [BuddyState.idle, .listening])
func openMicShowsListeningEvenBeforeBrainUpdatesLabel(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: true)
    #expect(activity.displayLabel == .listening)
    #expect(activity.isActive)
    #expect(StatusIcon.dot(for: activity, status: .connected) == .active)
    #expect(!StatusIcon.image(activity: activity, status: .connected).isTemplate)
}

@Test(arguments: [BuddyState.thinking, .working, .waiting])
func tasksKeepTheirStatusWithTheMicClosed(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: false)
    #expect(activity.displayLabel == label)
    #expect(activity.isActive)
}

@Test func pausedTaskKeepsItsLabelAndReflectsWhetherTheMicIsOpen() {
    let closed = MenuBarActivity(label: .paused, microphoneOpen: false)
    let open = MenuBarActivity(label: .paused, microphoneOpen: true)
    #expect(closed.displayLabel == .paused)
    #expect(!closed.isActive)
    #expect(open.isActive)
    #expect(StatusIcon.dot(for: closed, status: .connected) == .attention)
}

@Test func statusIconDotDistinguishesOfflineWaitingAndActive() {
    let idle = MenuBarActivity(label: .idle, microphoneOpen: false)
    #expect(StatusIcon.dot(for: idle, status: .unreachable("down")) == .error)
    #expect(StatusIcon.dot(for: idle, status: .connecting) == .attention)
    #expect(StatusIcon.dot(for: idle, status: .off) == .none)
    #expect(StatusIcon.image(dot: .none).isTemplate)
    #expect(!StatusIcon.image(dot: .error).isTemplate)
}

@Test func themeIsDarkDistinguishesLightAquaFromDarkAqua() throws {
    let light = try #require(NSAppearance(named: .aqua))
    let dark = try #require(NSAppearance(named: .darkAqua))
    #expect(!Theme.isDark(light), "light Aqua must never resolve as dark")
    #expect(Theme.isDark(dark), "dark Aqua must resolve as dark")
}

@Test func controlSocketPathUsesActiveBrainPortThenURLThenFallback() {
    let home = URL(fileURLWithPath: "/tmp/test-home")
    #expect(AppDelegate.controlSocketPath(listeningPort: 9123, brainURL: "ws://127.0.0.1:8765/session", home: home)
        == "/tmp/test-home/.xdive/control-9123.sock")
    #expect(AppDelegate.controlSocketPath(listeningPort: nil, brainURL: "ws://127.0.0.1:9444/session", home: home)
        == "/tmp/test-home/.xdive/control-9444.sock")
    #expect(AppDelegate.controlSocketPath(listeningPort: nil, brainURL: "not-a-url", home: home)
        == "/tmp/test-home/.xdive/control-8765.sock")
}
