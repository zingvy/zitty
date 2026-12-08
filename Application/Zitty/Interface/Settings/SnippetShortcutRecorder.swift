//
//  SnippetShortcutRecorder.swift
//  Tamio (macOS)
//

import AppKit
import SwiftUI
import TamioDesign

struct SnippetShortcutRecorder: View {
    @State private var shortcut = SnippetShortcut.current
    @State private var recording = false
    @State private var keyMonitor: Any?

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Press keys…" : shortcut.display)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minWidth: 96)
            }
            .buttonStyle(.rx(size: .small))
            .help(recording ? "Press a shortcut, or Esc to cancel." : "Click, then press a new shortcut.")
            if shortcut != .default {
                Button("Reset") {
                    shortcut = .default
                    shortcut.save()
                }
                .buttonStyle(.rx(.plain, size: .small))
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        guard !recording else { return }
        recording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated { stop() }
                return nil
            }
            guard let captured = SnippetShortcut(event: event) else {
                NSSound.beep()
                return nil
            }
            MainActor.assumeIsolated {
                shortcut = captured
                shortcut.save()
                stop()
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
