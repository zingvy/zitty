//
//  PasswordPromptDetector.swift
//  TamioModule
//
//  Recognizes the line a program on the far end leaves on screen while it
//  waits for a password. The SSH connection carries only bytes; there is no
//  protocol event for "the remote pty turned echo off", so this reads the
//  last line of output and matches the prompts programs print.
//

import Foundation

/// A password request read from a terminal's output.
public struct PasswordPrompt: Equatable, Sendable {
    public let text: String

    public init(text: String) {
        self.text = text
    }
}

struct PasswordPromptDetector: Sendable {
    /// Enough for a prompt and the line above it; output older than this
    /// cannot be the line the program is waiting on.
    private static let tailLimit = 4096

    private var tail = ""
    /// Counts output pieces that end a line, so the same prompt printed
    /// again after an error is a new request while a repaint is not.
    private var lineEpoch = 0
    private var lastPromptLine: String?
    private var lastPromptEpoch = -1

    mutating func consume(_ output: String) {
        guard !output.isEmpty else { return }
        tail += output
        if tail.count > Self.tailLimit {
            tail = String(tail.suffix(Self.tailLimit))
        }
        if output.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            lineEpoch += 1
        }
    }

    /// The prompt waiting on the current line, once per occurrence.
    mutating func prompt() -> PasswordPrompt? {
        let line = Self.currentLine(in: Self.strippingANSI(tail))
        guard !line.isEmpty, Self.isPasswordPrompt(line), line != lastPromptLine || lineEpoch != lastPromptEpoch else { return nil }
        lastPromptLine = line
        lastPromptEpoch = lineEpoch
        return PasswordPrompt(text: line)
    }

    /// The line just answered or dismissed: do not offer it again until it
    /// has been redrawn as a new occurrence.
    mutating func suppressCurrent() {
        lastPromptLine = Self.currentLine(in: Self.strippingANSI(tail))
        lastPromptEpoch = lineEpoch
    }

    mutating func reset() {
        tail = ""
        lineEpoch = 0
        lastPromptLine = nil
        lastPromptEpoch = -1
    }
}

private extension PasswordPromptDetector {
    /// A line break after a prompt leaves the cursor on a new, empty line;
    /// that is not a prompt even though the line above it was. Splitting
    /// without dropping empty pieces keeps the trailing one.
    static func currentLine(in text: String) -> String {
        // A carriage return and a line feed are one Character in Swift, so
        // split them apart before splitting on a line feed.
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let pieces = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        return String(pieces.last ?? "").trimmingCharacters(in: .whitespaces)
    }

    static let promptPatterns: [NSRegularExpression] = [
        #"^\[sudo\] password for .+[:：]$"#,
        #"^password[:：]$"#,
        #"^password for .+[:：]$"#,
        #"^enter password( for .+)?[:：]$"#,
        #"^enter pass ?phrase for .+[:：]$"#,
        #"^\(current\) unix password[:：]$"#,
        #"^.+@.+['’]s password[:：]$"#,
        #"^doas .+ password[:：]$"#,
        #"^passphrase[:：]$"#,
        #"^.*密码[:：]$"#,
    ].compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }

    static func isPasswordPrompt(_ line: String) -> Bool {
        let lower = line.lowercased()
        // A new password is a change, not a sign-in; verification codes are
        // not passwords either. Never fill those.
        if lower.contains("new password")
            || lower.contains("retype")
            || lower.contains("verification code")
            || line.contains("新密码")
            || line.contains("确认密码")
            || line.contains("验证码")
        {
            return false
        }
        let range = NSRange(line.startIndex ..< line.endIndex, in: line)
        return promptPatterns.contains { $0.firstMatch(in: line, options: [], range: range) != nil }
    }

    /// Removes CSI, OSC and other escape sequences and non-printing control
    /// characters, keeping the line breaks that `currentLine` needs.
    static func strippingANSI(_ text: String) -> String {
        var result = ""
        var iterator = text.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            guard scalar.value != 0x1B else {
                guard let next = iterator.next() else { break }
                switch next.value {
                case 0x5B:
                    // CSI: parameters until a final byte.
                    while let s = iterator.next(), !(s.value >= 0x40 && s.value <= 0x7E) {}
                case 0x5D:
                    // OSC: until BEL or ST (ESC \).
                    while let s = iterator.next() {
                        if s.value == 0x07 {
                            break
                        }
                        if s.value == 0x1B {
                            _ = iterator.next()
                            break
                        }
                    }
                case 0x28, 0x29, 0x2A, 0x2B:
                    _ = iterator.next()
                default:
                    break
                }
                continue
            }
            if scalar.value < 0x20, scalar.value != 0x0A, scalar.value != 0x0D, scalar.value != 0x09 {
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        return result
    }
}
