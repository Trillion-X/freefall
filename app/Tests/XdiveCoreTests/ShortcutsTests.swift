import Foundation
import Testing
@testable import XdiveCore

@Suite struct ShortcutsTests {
    @Test func defaultTalkIsControlOptionModifierChord() {
        let talk = Shortcut.defaultTalk
        #expect(talk.isModifierOnly)
        #expect(talk.keyCode == Shortcut.modifierOnlyKeyCode)
        #expect(talk.modifiers == [.control, .option])
        #expect(talk.display == "⌃⌥")
        #expect(talk.keyCaps == ["⌃ control", "⌥ option"])
        #expect(talk.words == "Control and Option")
        #expect(SystemShortcuts.talkDefault == Shortcut.defaultTalk)
        #expect(SystemShortcuts.defaultTalk(symbolicHotKeys: nil, keyboardSources: 4) == Shortcut.defaultTalk)
        #expect(ShortcutRules.conflict(talk) == nil)
        #expect(ShortcutRules.allowed(talk))
    }

    @Test func modifierOnlyStringsParseAndRoundTripThroughCodable() throws {
        for raw in ["ctrl+opt", "control+option", "⌃+⌥", "⌃⌥", "⌥⌃", "⌃ ⌥"] {
            let parsed = try #require(Shortcut.parse(raw), "Failed to parse \(raw)")
            #expect(parsed == Shortcut.defaultTalk, "\(raw)")
            #expect(parsed.isModifierOnly)
            #expect(parsed.display == "⌃⌥")
            let data = try JSONEncoder().encode(parsed)
            let decoded = try JSONDecoder().decode(Shortcut.self, from: data)
            #expect(decoded == parsed)
            #expect(decoded.isModifierOnly)
        }

        // Backward-compatible decoding of legacy key+modifier and alternate isModifierOnly payloads.
        let legacyJSON = Data(#"{"keyCode":49,"modifiers":["control"]}"#.utf8)
        let legacy = try JSONDecoder().decode(Shortcut.self, from: legacyJSON)
        #expect(legacy == Shortcut.legacyDefaultTalk)
        #expect(!legacy.isModifierOnly)
        #expect(legacy.display == "⌃Space")
        #expect(legacy.keyCaps == ["⌃ control", "space"])

        let altJSON = Data(#"{"isModifierOnly":true,"modifiers":["control","option"]}"#.utf8)
        let alt = try JSONDecoder().decode(Shortcut.self, from: altJSON)
        #expect(alt == Shortcut.defaultTalk)
        #expect(alt.isModifierOnly)

        // Single modifier alone is rejected.
        #expect(Shortcut.parse("ctrl") == nil)
        #expect(Shortcut.parse("⌃") == nil)
        #expect(!ShortcutRules.allowed(Shortcut.modifierOnly([.control])))
    }

    @Test func customKeyPlusModifierShortcutsKeepWorking() throws {
        let ctrlSpace = try #require(Shortcut.parse("ctrl+space"))
        #expect(!ctrlSpace.isModifierOnly)
        #expect(ctrlSpace.keyCode == 49)
        #expect(ctrlSpace.modifiers == [.control])
        #expect(ctrlSpace.display == "⌃Space")
        #expect(ctrlSpace.keyCaps == ["⌃ control", "space"])

        let custom = try #require(Shortcut.parse("opt+cmd+k"))
        #expect(!custom.isModifierOnly)
        #expect(custom.display == "⌥⌘K")
        #expect(custom.keyCaps == ["⌥ option", "⌘ command", "K"])
    }

    @Test func modifierChordDetectorBasicPressHoldRelease() {
        var d = ModifierChordDetector(chord: [.control, .option])
        #expect(!d.isHeld)

        // Press Control alone -> idle
        #expect(d.flagsChanged([.control], at: 1.0) == .none)
        #expect(!d.isHeld)

        // Add Option -> down!
        #expect(d.flagsChanged([.control, .option], at: 1.05) == .down)
        #expect(d.isHeld)

        // Duplicate flagsChanged while held -> none
        #expect(d.flagsChanged([.control, .option], at: 1.20) == .none)
        #expect(d.isHeld)

        // Release Option -> up!
        #expect(d.flagsChanged([.control], at: 2.0) == .up)
        #expect(!d.isHeld)

        // Release Control -> none
        #expect(d.flagsChanged([], at: 2.05) == .none)
        #expect(!d.isHeld)

        // Releasing Control first also fires up!
        #expect(d.flagsChanged([.control, .option], at: 3.0) == .down)
        #expect(d.flagsChanged([.option], at: 3.5) == .up)
        #expect(d.flagsChanged([], at: 3.55) == .none)
    }

    @Test func modifierChordDetectorIgnoresCapsLockNumPadAndFnFlags() {
        var d = ModifierChordDetector(chord: [.control, .option])
        let capsLock: UInt64 = 0x0001_0000
        let numericPad: UInt64 = 0x0020_0000
        let functionKey: UInt64 = 0x0080_0000
        let ctrl: UInt64 = 0x0004_0000
        let opt: UInt64 = 0x0008_0000

        #expect(d.flagsChanged(rawFlags: capsLock | ctrl, at: 1.0) == .none)
        #expect(d.flagsChanged(rawFlags: capsLock | numericPad | functionKey | ctrl | opt, at: 1.1) == .down)
        #expect(d.flagsChanged(rawFlags: capsLock | ctrl | opt, at: 1.3) == .none)
        #expect(d.flagsChanged(rawFlags: capsLock | ctrl, at: 1.8) == .up)
    }

    @Test func modifierChordDetectorDoesNotFalselyTriggerOnExtraModifiers() {
        var d = ModifierChordDetector(chord: [.control, .option])

        // Pressing ⌃⌥⌘ (starting with ⌘ or adding ⌘ before ⌥) never triggers,
        // and releasing ⌘ first does not falsely trigger ⌃⌥.
        #expect(d.flagsChanged([.control], at: 1.0) == .none)
        #expect(d.flagsChanged([.control, .cmd], at: 1.02) == .none)
        #expect(d.flagsChanged([.control, .option, .cmd], at: 1.04) == .none)
        #expect(!d.isHeld)

        // Releasing ⌘ leaves ⌃⌥ momentarily — must stay suppressed!
        #expect(d.flagsChanged([.control, .option], at: 1.10) == .none)
        #expect(!d.isHeld)

        // Releasing ⌥ clears suppression, and a fresh ⌃⌥ triggers normally.
        #expect(d.flagsChanged([.control], at: 1.15) == .none)
        #expect(d.flagsChanged([.control, .option], at: 1.50) == .down)
        #expect(d.flagsChanged([], at: 2.00) == .up)
    }

    @Test func modifierChordDetectorCancelsOnImmediateKeyDownOrExtraModifier() {
        var d = ModifierChordDetector(chord: [.control, .option], keyInterruptWindow: 0.12)

        // Simulate window snapping shortcut: ⌃⌥← within 60ms.
        #expect(d.flagsChanged([.control, .option], at: 10.0) == .down)
        #expect(d.nonModifierKeyDown(at: 10.06) == .cancel)
        #expect(!d.isHeld)
        // Releasing modifiers afterwards must not fire .up.
        #expect(d.flagsChanged([.control], at: 10.10) == .none)
        #expect(d.flagsChanged([], at: 10.12) == .none)

        // Adding ⌘ within 120ms also cancels cleanly.
        #expect(d.flagsChanged([.control, .option], at: 20.0) == .down)
        #expect(d.flagsChanged([.control, .option, .cmd], at: 20.05) == .cancel)
        #expect(d.flagsChanged([.control, .option], at: 20.10) == .none)
        #expect(d.flagsChanged([], at: 20.15) == .none)

        // A stray keyDown AFTER 120ms while actively talking does not cancel the hold.
        #expect(d.flagsChanged([.control, .option], at: 30.0) == .down)
        #expect(d.nonModifierKeyDown(at: 30.50) == .none)
        #expect(d.isHeld)
        #expect(d.flagsChanged([.control], at: 31.0) == .up)
    }
}
