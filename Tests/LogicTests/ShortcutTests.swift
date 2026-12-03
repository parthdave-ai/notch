import AppKit
import Carbon.HIToolbox
import Testing
@testable import Logic

// Hotkeys.swift: each shortcut is saved as "key code,modifiers,label", e.g. "1,6144,⌃⌥S".
// `Hotkeys.label` is the app's own, here reading shortcuts this test process puts in memory only: nothing is written
// and no shortcut is put to work.

/// A shortcut saved as `text`, under a tool name of the test's own, as `Hotkeys.label` reads it.
@MainActor func label(of text: String) -> String {
    let tool = "TEST.\(UUID().uuidString)"
    UserDefaults.standard.register(defaults: ["shortcut." + tool: text])   // in memory, for this process only
    return Hotkeys.label(tool)
}

/// A key press, as Settings gets it when a new shortcut is set.
func press(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
}

// The standard shortcuts are the ones Prefs registers at launch. Each is read under a tool name of the test's own, so
// the test does not depend on what other tests have registered.
@MainActor @Test func theStandardShortcutsReadAsSettingsShowsThem() throws {
    let standard = try Hotkeys.tools.map { try #require(Prefs.defaults[Prefs.shortcut($0)] as? String) }
    #expect(standard.map(label(of:)) == ["⌃⌥S", "⌃⌥T", "⌃⌥R", "⇪D"])
}

@MainActor @Test func keyPressesAreSavedAsTheStandardOnesAre() {
    #expect(Hotkeys.encoded(from: press(kVK_ANSI_S, "s", [.control, .option])) == "1,6144,⌃⌥S")
    #expect(Hotkeys.encoded(from: press(kVK_ANSI_D, "d", [.control, .option, .shift, .command])) == "2,6912,⇪D")   // the hyper key
}

@MainActor @Test func theCommaKeyKeepsItsLabel() {
    let text = Hotkeys.encoded(from: press(kVK_ANSI_Comma, ",", [.control, .option]))
    #expect(text == "43,6144,⌃⌥,")
    #expect(label(of: text) == "⌃⌥,")   // only the first two commas divide the text
}

@MainActor @Test func savedShortcutsReadBackAsTheirLabels() {
    for (code, characters, flags, shown) in [(kVK_ANSI_T, "t", [.control, .option], "⌃⌥T"), (kVK_F5, "\u{F708}", [.control], "⌃F5"),
                                              (kVK_Space, " ", [.shift, .command], "⇧⌘SPACE")] as [(Int, String, NSEvent.ModifierFlags, String)] {
        #expect(label(of: Hotkeys.encoded(from: press(code, characters, flags))) == shown)
    }
}

@MainActor @Test func functionKeysAndKeysThatPrintNothingAreNamed() {
    #expect(Hotkeys.encoded(from: press(kVK_JIS_Kana, "", [.control])) == "\(kVK_JIS_Kana),4096,⌃KEY \(kVK_JIS_Kana)")
    #expect(Hotkeys.encoded(from: press(kVK_F1, "\u{F704}", [.control])) == "122,4096,⌃F1")
    #expect(Hotkeys.encoded(from: press(kVK_F15, "\u{F712}", [.control])) == "113,4096,⌃F15")
    #expect(Hotkeys.encoded(from: press(kVK_PageDown, "\u{F72D}", [.control])) == "121,4096,⌃PAGE DOWN")
    #expect(Hotkeys.encoded(from: press(kVK_F12, "\u{F70F}", [.option])) == "111,2048,⌥F12")
    #expect(Hotkeys.encoded(from: press(kVK_Space, " ", [.shift, .command])) == "49,768,⇧⌘SPACE")
    #expect(Hotkeys.encoded(from: press(kVK_LeftArrow, "\u{F702}", [.control, .option])) == "123,6144,⌃⌥←")
}

@MainActor @Test func malformedStoredShortcutDoesNotCrash() {
    #expect(label(of: "") == "")
    #expect(label(of: "only-one-part") == "")
    #expect(label(of: "1,6144") == "")
}

@MainActor @Test func hiddenToolsReleaseTheirShortcutsAndMalformedBindingsCannotReserveTypingKeys() throws {
    let suite = "notch.shortcuts." + UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    settings.set("SHOT", forKey: Prefs.hidden)
    for tool in ["SHOT", "TEXT"] { settings.set("1,6144,⌃⌥S", forKey: Prefs.shortcut(tool)) }
    #expect(Hotkeys.registration(for: "SHOT", in: settings) == nil)
    #expect(Hotkeys.registration(for: "TEXT", in: settings)?.code == 1)
    settings.set("", forKey: Prefs.hidden)
    #expect(Hotkeys.registration(for: "SHOT", in: settings)?.modifiers == 6144)
    for binding in ["8,0", "8,0,C", "8,6144,", "-1,6144,⌃⌥C", "65536,6144,⌃⌥C", "8,15,⌃⌥C"] {
        settings.set(binding, forKey: Prefs.shortcut("TEXT"))
        #expect(Hotkeys.registration(for: "TEXT", in: settings) == nil)
    }
}
