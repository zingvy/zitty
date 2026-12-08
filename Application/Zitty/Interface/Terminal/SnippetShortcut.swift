//
//  SnippetShortcut.swift
//  Tamio (macOS)
//
//  The configurable app shortcut that opens the snippets panel for the
//  terminal in front.
//

import AppKit
import Foundation

struct SnippetShortcut: Codable, Equatable {
    var key: String
    var command: Bool
    var shift: Bool
    var option: Bool
    var control: Bool

    static let storageKey = "sb.moe.zitty.snippetShortcut"

    static let `default` = SnippetShortcut(
        key: "p",
        command: true,
        shift: true,
        option: false,
        control: false
    )

    static var current: SnippetShortcut {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(SnippetShortcut.self, from: data)
        else { return .default }
        return value
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    var display: String {
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        return text + key.uppercased()
    }

    init(key: String, command: Bool, shift: Bool, option: Bool, control: Bool) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.intersection([.command, .control, .option]).isEmpty == false else { return nil }
        guard let characters = event.charactersIgnoringModifiers?.lowercased(),
              let first = characters.first,
              !first.isWhitespace,
              !first.isNewline
        else { return nil }
        key = String(first)
        command = flags.contains(.command)
        shift = flags.contains(.shift)
        option = flags.contains(.option)
        control = flags.contains(.control)
    }

    func matches(_ event: NSEvent) -> Bool {
        guard !event.isARepeat else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let expected: NSEvent.ModifierFlags = [
            command ? .command : [],
            shift ? .shift : [],
            option ? .option : [],
            control ? .control : [],
        ].reduce(into: []) { $0.formUnion($1) }
        guard flags.intersection([.command, .shift, .option, .control]) == expected else { return false }
        guard let characters = event.charactersIgnoringModifiers?.lowercased() else { return false }
        return characters == key
    }
}
